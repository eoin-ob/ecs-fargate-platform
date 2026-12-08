package main

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"syscall"
	"time"
)

// Set at build time with -ldflags "-X main.version=... -X main.broken=true".
var (
	version = "dev"
	broken  = "false"
)

func main() {
	logger := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	host, _ := os.Hostname()

	mux := http.NewServeMux()

	// Basic info endpoint: shows which version/task served the request.
	mux.HandleFunc("GET /", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, map[string]string{
			"service": "ecs-demo",
			"version": version,
			"host":    host,
			"time":    time.Now().UTC().Format(time.RFC3339),
		})
	})

	// ALB target group health check. A "broken" build fails it on purpose,
	// so you can watch the ECS deployment circuit breaker roll back.
	mux.HandleFunc("GET /health", func(w http.ResponseWriter, r *http.Request) {
		if broken == "true" {
			http.Error(w, "unhealthy (broken build)", http.StatusInternalServerError)
			return
		}
		w.Write([]byte("ok"))
	})

	// CPU-heavy endpoint for load testing the autoscaling policy.
	// /work?n=200000 hashes n times.
	mux.HandleFunc("GET /work", func(w http.ResponseWriter, r *http.Request) {
		n, err := strconv.Atoi(r.URL.Query().Get("n"))
		if err != nil || n <= 0 || n > 5_000_000 {
			n = 200_000
		}
		sum := sha256.Sum256([]byte(host))
		for i := 0; i < n; i++ {
			sum = sha256.Sum256(sum[:])
		}
		writeJSON(w, http.StatusOK, map[string]any{"iterations": n, "host": host})
	})

	srv := &http.Server{
		Addr:              ":8080",
		Handler:           logRequests(logger, mux),
		ReadHeaderTimeout: 5 * time.Second,
	}

	// ECS sends SIGTERM before stopping a task; drain in-flight requests.
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, os.Interrupt)
	defer stop()

	go func() {
		logger.Info("starting", "version", version, "broken", broken, "addr", srv.Addr)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			logger.Error("server error", "err", err)
			os.Exit(1)
		}
	}()

	<-ctx.Done()
	logger.Info("shutting down")
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	if err := srv.Shutdown(shutdownCtx); err != nil {
		logger.Error("shutdown error", "err", err)
	}
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(v)
}

func logRequests(logger *slog.Logger, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		next.ServeHTTP(w, r)
		if r.URL.Path != "/health" { // keep health-check noise out of the logs
			logger.Info("request", "method", r.Method, "path", r.URL.Path, "duration_ms", time.Since(start).Milliseconds())
		}
	})
}
