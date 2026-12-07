package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"sync"
	"syscall"
	"time"

	amqp "github.com/rabbitmq/amqp091-go"
)

// Walking skeleton: the gate publishes a test message to RabbitMQ and the worker logs it.
// Phase 2 replaces POST /test-message with the real POST /events (auth, validation, rate limit).

const queueName = "skeleton.test"

// broker owns one connection and one confirm-mode channel, and reconnects lazily.
type broker struct {
	url  string
	log  *slog.Logger
	mu   sync.Mutex
	conn *amqp.Connection
	ch   *amqp.Channel
}

// channel returns a live channel, (re)connecting if the connection or channel is gone.
func (b *broker) channel() (*amqp.Channel, error) {
	b.mu.Lock()
	defer b.mu.Unlock()

	if b.conn != nil && !b.conn.IsClosed() && b.ch != nil && !b.ch.IsClosed() {
		return b.ch, nil
	}
	if b.conn != nil && !b.conn.IsClosed() {
		_ = b.conn.Close()
	}

	conn, err := amqp.Dial(b.url)
	if err != nil {
		return nil, err
	}
	ch, err := conn.Channel()
	if err != nil {
		_ = conn.Close()
		return nil, err
	}
	// Publisher confirms: the broker tells us when it has taken responsibility for a message.
	if err := ch.Confirm(false); err != nil {
		_ = conn.Close()
		return nil, err
	}
	if _, err := ch.QueueDeclare(queueName, true, false, false, false, nil); err != nil {
		_ = conn.Close()
		return nil, err
	}
	b.conn, b.ch = conn, ch
	b.log.Info("connected to rabbitmq", "queue", queueName)
	return ch, nil
}

func (b *broker) ready() bool {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.conn != nil && !b.conn.IsClosed() && b.ch != nil && !b.ch.IsClosed()
}

// keepConnected makes readiness reflect the broker state without waiting for a request.
func (b *broker) keepConnected(ctx context.Context) {
	failing := false
	tick := time.NewTicker(3 * time.Second)
	defer tick.Stop()
	for {
		if _, err := b.channel(); err != nil {
			if !failing {
				b.log.Warn("rabbitmq not reachable", "error", err.Error())
			}
			failing = true
		} else {
			failing = false
		}
		select {
		case <-ctx.Done():
			return
		case <-tick.C:
		}
	}
}

// publish returns nil only after the broker has confirmed the message.
func (b *broker) publish(ctx context.Context, id string, body []byte) error {
	ch, err := b.channel()
	if err != nil {
		return err
	}
	dc, err := ch.PublishWithDeferredConfirmWithContext(ctx, "", queueName, false, false, amqp.Publishing{
		ContentType:  "application/json",
		DeliveryMode: amqp.Persistent,
		MessageId:    id,
		Timestamp:    time.Now().UTC(),
		Body:         body,
	})
	if err != nil {
		return err
	}
	acked, err := dc.WaitContext(ctx)
	if err != nil {
		return err
	}
	if !acked {
		return errors.New("broker nacked the message")
	}
	return nil
}

func (b *broker) close() {
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.conn != nil && !b.conn.IsClosed() {
		_ = b.conn.Close()
	}
}

func newID() string {
	buf := make([]byte, 16)
	_, _ = rand.Read(buf)
	return hex.EncodeToString(buf)
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func main() {
	log := slog.New(slog.NewJSONHandler(os.Stdout, nil)).With("service", "gate")

	url := os.Getenv("RABBITMQ_URL")
	if url == "" {
		log.Error("RABBITMQ_URL is not set")
		os.Exit(1)
	}
	addr := os.Getenv("LISTEN_ADDR")
	if addr == "" {
		addr = ":8080"
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	b := &broker{url: url, log: log}
	go b.keepConnected(ctx)

	mux := http.NewServeMux()

	// Liveness: the process is up.
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
	})

	// Readiness: the broker connection is up.
	mux.HandleFunc("GET /readyz", func(w http.ResponseWriter, r *http.Request) {
		if !b.ready() {
			writeJSON(w, http.StatusServiceUnavailable, map[string]string{"status": "rabbitmq_unavailable"})
			return
		}
		writeJSON(w, http.StatusOK, map[string]string{"status": "ready"})
	})

	// Throwaway skeleton route. Replaced by POST /events in Phase 2.
	mux.HandleFunc("POST /test-message", func(w http.ResponseWriter, r *http.Request) {
		id := newID()
		body, _ := json.Marshal(map[string]any{
			"id":      id,
			"source":  "gate",
			"sent_at": time.Now().UTC().Format(time.RFC3339Nano),
			"note":    "skeleton test message",
		})

		pubCtx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
		defer cancel()
		if err := b.publish(pubCtx, id, body); err != nil {
			// Never reply 202 unless the broker confirmed. Keep the cause in the log, not the response.
			log.Error("publish failed", "id", id, "error", err.Error())
			writeJSON(w, http.StatusServiceUnavailable, map[string]string{"error": "queue_unavailable"})
			return
		}
		log.Info("test message published", "id", id)
		writeJSON(w, http.StatusAccepted, map[string]any{"id": id, "queued": true})
	})

	srv := &http.Server{
		Addr:              addr,
		Handler:           mux,
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      10 * time.Second,
		IdleTimeout:       60 * time.Second,
	}

	go func() {
		log.Info("gate listening", "addr", addr)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Error("server failed", "error", err.Error())
			os.Exit(1)
		}
	}()

	<-ctx.Done()
	log.Info("shutting down")
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	_ = srv.Shutdown(shutdownCtx)
	b.close()
}
