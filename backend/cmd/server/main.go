package main

import (
	"context"
	"errors"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"dodo-universe-backend/internal/admin"
	"dodo-universe-backend/internal/auth"
	"dodo-universe-backend/internal/config"
	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/internal/location"
	"dodo-universe-backend/internal/middleware"
	"dodo-universe-backend/internal/notification"
	"dodo-universe-backend/internal/order"
	"dodo-universe-backend/internal/payment"
	"dodo-universe-backend/internal/provider"
	"dodo-universe-backend/internal/requestquote"
	"dodo-universe-backend/internal/review"
	"dodo-universe-backend/internal/servicemgmt"
	"dodo-universe-backend/internal/storage"
	"dodo-universe-backend/internal/user"
	"dodo-universe-backend/pkg/response"
)

func main() {
	if err := config.LoadEnv(); err != nil && !errors.Is(err, os.ErrNotExist) {
		log.Printf("Notice: could not load root .env file: %v", err)
	}

	cfg, err := config.Load()
	if err != nil {
		log.Fatalf("FATAL: Configuration error: %v", err)
	}

	log.Printf("Starting DODO Universe Backend [%s mode] on port %s...", cfg.Environment, cfg.Port)

	// Database initialization
	var store database.Store

	if cfg.UseMemoryStore {
		log.Println("Explicit in-memory store requested (STORAGE_TYPE=memory or USE_MEMORY_STORE=true).")
		store = database.NewMemoryStore()
	} else if cfg.DatabaseURL != "" {
		log.Println("Connecting to PostgreSQL database...")
		store, err = database.NewPostgresStore(cfg.DatabaseURL)
		if err != nil {
			log.Fatalf("FATAL: Failed to connect to PostgreSQL: %v", err)
		}
		log.Println("Connected to PostgreSQL successfully.")
	} else {
		if cfg.IsProduction() {
			log.Fatalf("FATAL: DATABASE_URL must be specified in production mode.")
		}
		if cfg.StorageType == "postgres" {
			log.Fatalf("FATAL: STORAGE_TYPE is set to 'postgres' but DATABASE_URL is empty.")
		}
		log.Println("No DATABASE_URL configured in development. Running with in-memory database store.")
		store = database.NewMemoryStore()
	}
	defer store.Close()

	// Auth token manager and OTP provider
	tokenManager := auth.NewTokenManager(cfg.JWTSecret, cfg.JWTExpiryMinutes, cfg.RefreshExpiryDays)
	devRecorder := auth.NewInMemDeliveryRecorder()

	var smsProv auth.SMSProvider
	if cfg.SMSProvider == "msg91" && cfg.MSG91AuthKey != "" && cfg.MSG91TemplateID != "" {
		smsProv = auth.NewMSG91SMSProvider(cfg.MSG91AuthKey, cfg.MSG91TemplateID, cfg.MSG91SenderID, "", nil)
		log.Println("MSG91 SMS OTP provider initialized.")
	} else if cfg.IsProduction() {
		log.Println("WARNING: SMS_PROVIDER/MSG91 credentials are not configured in production; SMS OTP dispatch will fail.")
	}

	var emailProv auth.EmailProvider
	if cfg.EmailProvider == "resend" && cfg.ResendAPIKey != "" && cfg.EmailFrom != "" {
		emailProv = auth.NewResendEmailProvider(cfg.ResendAPIKey, cfg.EmailFrom, "", nil)
		log.Println("Resend Email OTP provider initialized.")
	} else if cfg.IsProduction() {
		log.Println("WARNING: EMAIL_PROVIDER/RESEND_API_KEY/EMAIL_FROM are not configured in production; Email OTP dispatch will fail.")
	}

	otpProvider := auth.NewOTPProvider(cfg.IsDevelopment(), cfg.DevOTP, store.DevTestNumbers(), smsProv, emailProv, devRecorder)
	authMiddleware := middleware.Authenticate(cfg.JWTSecret)

	// Private Document Storage (Supabase Storage in production/postgres; memory store only when USE_MEMORY_STORE)
	var docStorage storage.DocumentStorage
	var imgStorage storage.ImageStorage
	if cfg.SupabaseURL != "" && cfg.SupabaseServiceRoleKey != "" {
		docStorage, err = storage.NewSupabaseDocumentStorage(cfg.SupabaseURL, cfg.SupabaseServiceRoleKey, cfg.SupabaseStorageBucket, nil)
		if err != nil {
			log.Fatalf("FATAL: Failed to initialize Supabase Storage client: %v", err)
		}
		log.Printf("Supabase private document storage initialized (bucket: %s).", cfg.SupabaseStorageBucket)

		imgStorage, err = storage.NewSupabaseImageStorage(cfg.SupabaseURL, cfg.SupabaseServiceRoleKey, storage.DefaultMarketplaceImagesBucket, nil)
		if err != nil {
			log.Fatalf("FATAL: Failed to initialize Supabase public image storage client: %v", err)
		}
		log.Printf("Supabase public image storage initialized (bucket: %s).", storage.DefaultMarketplaceImagesBucket)
	} else if cfg.IsProduction() {
		log.Fatalf("FATAL: SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are required in production for document storage.")
	} else if cfg.UseMemoryStore || cfg.StorageType == "memory" {
		log.Println("Using in-memory document and image storage (explicit memory store mode).")
		docStorage = storage.NewMemoryDocumentStorage()
		imgStorage = storage.NewMemoryImageStorage()
	} else {
		log.Println("WARNING: SUPABASE_SERVICE_ROLE_KEY is not set; document and image uploads will return storage-not-configured error.")
		docStorage = storage.UnconfiguredDocumentStorage{}
	}

	// Core domain services
	authSvc := auth.NewService(store, tokenManager, otpProvider, cfg.IsDevelopment())
	userSvc := user.NewService(store)
	providerSvc := provider.NewServiceWithStorages(store, docStorage, imgStorage)
	serviceMgmtSvc := servicemgmt.NewService(store)
	orderSvc := order.NewService(store)
	var requestQuoteRepo requestquote.Repository = requestquote.NewMemoryRepository()
	var reviewRepo review.Repository = review.NewMemoryRepository()
	if pgStore, ok := store.(*database.PostgresStore); ok {
		requestQuoteRepo = requestquote.NewPostgresRepository(pgStore.DB())
		reviewRepo = review.NewPostgresRepository(pgStore.DB())
	}
	requestQuoteSvc := requestquote.NewServiceWithRepo(requestQuoteRepo)
	reviewSvc := review.NewService(reviewRepo)
	notificationSvc := notification.NewService(store)
	var paymentRepo payment.Repository = payment.NewMemoryRepository()
	if pgStore, ok := store.(*database.PostgresStore); ok {
		paymentRepo = payment.NewPostgresRepository(pgStore.DB())
	}
	rzpClient := payment.NewRazorpayClient(cfg.RazorpayKeyID, cfg.RazorpayKeySecret, cfg.RazorpayWebhookSecret, "", nil)
	paymentSvc := payment.NewServiceWithStore(paymentRepo, rzpClient, store)
	adminSvc := admin.NewServiceWithStorages(store, docStorage, imgStorage, cfg.AdminJWTSecret, cfg.JWTExpiryMinutes, cfg.RefreshExpiryDays)
	adminAuthMiddleware := admin.Authenticate(cfg.AdminJWTSecret)

	// HTTP Multiplexer
	mux := http.NewServeMux()

	// 1. Health checks
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
		response.OK(w, map[string]interface{}{
			"status":      "healthy",
			"environment": cfg.Environment,
			"timestamp":   time.Now().UTC().Format(time.RFC3339),
			"database":    checkDB(store),
		})
	})
	mux.HandleFunc("GET /livez", func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte("ok"))
	})
	mux.HandleFunc("GET /readyz", func(w http.ResponseWriter, r *http.Request) {
		if err := store.Ping(r.Context()); err != nil {
			response.Error(w, http.StatusServiceUnavailable, "UNREADY", "Database not ready")
			return
		}
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte("ready"))
	})

	// 2. Register Microservice Handlers
	auth.NewHandler(authSvc).RegisterRoutes(mux, authMiddleware)
	user.NewHandler(userSvc).RegisterRoutes(mux, authMiddleware)
	provider.NewHandler(providerSvc, store).RegisterRoutes(mux, authMiddleware)
	servicemgmt.NewHandler(serviceMgmtSvc).RegisterRoutes(mux)
	order.NewHandler(orderSvc, store).RegisterRoutes(mux, authMiddleware)
	requestquote.NewHandler(requestQuoteSvc).RegisterRoutes(mux, authMiddleware)
	notification.NewHandler(notificationSvc).RegisterRoutes(mux, authMiddleware)
	paymentHandler := payment.NewHandler(paymentSvc)
	paymentHandler.RegisterRoutes(mux, authMiddleware)
	paymentHandler.RegisterAdminRoutes(mux, adminAuthMiddleware)
	reviewHandler := review.NewHandler(reviewSvc)
	reviewHandler.RegisterRoutes(mux, authMiddleware)
	reviewHandler.RegisterAdminRoutes(mux, adminAuthMiddleware)
	admin.NewHandler(adminSvc).RegisterRoutes(mux, adminAuthMiddleware)
	location.NewHandler(location.NewService()).RegisterRoutes(mux)

	// Apply Middlewares in chain: CORS -> Logger -> Recoverer -> mux
	handler := middleware.CORS(cfg.AllowedOrigins)(mux)
	handler = middleware.Logger(handler)
	handler = middleware.Recoverer(handler)

	server := &http.Server{
		Addr:         ":" + cfg.Port,
		Handler:      handler,
		ReadTimeout:  15 * time.Second,
		WriteTimeout: 45 * time.Second,
		IdleTimeout:  60 * time.Second,
	}

	// Background order expiry sweeper (releases unpaid 20m online orders & expired vendor-response deadlines)
	sweeperCtx, stopSweeper := context.WithCancel(context.Background())
	defer stopSweeper()
	go func() {
		ticker := time.NewTicker(60 * time.Second)
		defer ticker.Stop()
		for {
			select {
			case <-sweeperCtx.Done():
				return
			case <-ticker.C:
				_, _ = orderSvc.RunExpirySweep(sweeperCtx)
			}
		}
	}()

	// Graceful shutdown handling
	serverErrors := make(chan error, 1)
	go func() {
		log.Printf("DODO Universe Backend listening on http://localhost:%s", cfg.Port)
		serverErrors <- server.ListenAndServe()
	}()

	shutdown := make(chan os.Signal, 1)
	signal.Notify(shutdown, os.Interrupt, syscall.SIGTERM)

	select {
	case err := <-serverErrors:
		if err != nil && err != http.ErrServerClosed {
			log.Fatalf("Server stopped with error: %v", err)
		}
	case sig := <-shutdown:
		log.Printf("Caught signal %v, initiating graceful shutdown...", sig)
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()

		if err := server.Shutdown(ctx); err != nil {
			log.Printf("Server shutdown error: %v, forcing close", err)
			_ = server.Close()
		}
		log.Println("Server exited cleanly.")
	}
}

func checkDB(store database.Store) string {
	ctx, cancel := context.WithTimeout(context.Background(), 1*time.Second)
	defer cancel()
	if err := store.Ping(ctx); err != nil {
		return "degraded"
	}
	return "connected"
}
