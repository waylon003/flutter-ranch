package server

import (
	"crypto/ed25519"
	"crypto/rand"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5/pgxpool"
	"moxton-ranch/backend/internal/admin"
	"moxton-ranch/backend/internal/auth_system"
	"moxton-ranch/backend/internal/contract"
	"moxton-ranch/backend/internal/device_camera"
	"moxton-ranch/backend/internal/device_wool"
	"moxton-ranch/backend/internal/enterprise"
	"moxton-ranch/backend/internal/external_data"
	"moxton-ranch/backend/internal/farm_calendar"
	"moxton-ranch/backend/internal/farm_task"
	"moxton-ranch/backend/internal/finance"
	"moxton-ranch/backend/internal/fixed_asset"
	"moxton-ranch/backend/internal/inventory"
	"moxton-ranch/backend/internal/livestock"
	p "moxton-ranch/backend/internal/platform"
	"moxton-ranch/backend/internal/ranch_zone"
)

type Options struct {
	Social                *auth_system.Social
	RefreshDays           int
	EnableAdminAPI        bool
	RequireDeviceRegistry bool
	CORSAllowedOrigins    []string
	DB                    *pgxpool.Pool
	SigningKey            []byte
	Storage               p.ObjectStorage
	CodeSender            auth_system.CodeSender
	DevicePublicKeys      map[string]ed25519.PublicKey
	ClaimVerifier         device_wool.DeviceClaimVerifier
	GoogleMapsAPIKey      string
	GooglePlacesBaseURL   string
	GoogleWeatherAPIKey   string
	GoogleWeatherBaseURL  string
	MLAStatisticsBaseURL  string
	Now                   func() time.Time
}

func registerPhase1(router *gin.Engine, opts Options) {
	if opts.Now == nil {
		opts.Now = time.Now
	}
	if len(opts.SigningKey) == 0 {
		opts.SigningKey = make([]byte, 32)
		if _, err := rand.Read(opts.SigningKey); err != nil {
			panic(err)
		}
	}
	if len(opts.SigningKey) < 32 {
		panic("SigningKey must contain at least 32 bytes")
	}
	validator, err := contract.New()
	if err != nil {
		panic(err)
	}
	app := &p.App{DB: opts.DB, Contract: validator, SigningKey: opts.SigningKey, Storage: opts.Storage, Now: opts.Now}
	state := p.NewState(opts.Now)
	auth := &auth_system.Service{App: app, State: state, Sender: opts.CodeSender, RefreshDays: opts.RefreshDays, Social: opts.Social}
	auth.Register(router)
	g := router.Group("/api/v1")
	g.Use(auth.Authenticate())
	ranchZones := &ranch_zone.Service{App: app, State: state, GoogleMapsAPIKey: opts.GoogleMapsAPIKey, PlacesBaseURL: opts.GooglePlacesBaseURL}
	ranchZones.Register(g)
	herds := &livestock.Service{App: app}
	herds.Register(g)
	v2 := router.Group("/api/v2")
	v2.Use(auth.Authenticate())
	(&enterprise.Service{App: app}).Register(v2)
	(&fixed_asset.Service{App: app}).Register(v2)
	(&farm_task.Service{App: app}).Register(v2)
	(&farm_calendar.Service{App: app}).Register(v2)
	ranchZones.RegisterMapSummary(v2)
	(&finance.Service{App: app}).Register(v2)
	(&inventory.Service{App: app}).Register(v2)
	herds.RegisterMovements(v2)
	herds.RegisterV2Snapshot(v2)
	externalData := external_data.New(app, opts.GoogleWeatherAPIKey, opts.GoogleWeatherBaseURL, opts.MLAStatisticsBaseURL)
	externalData.Now = opts.Now
	externalData.Register(v2)
	claims := opts.ClaimVerifier
	if claims == nil {
		claims = &device_wool.Ed25519ClaimVerifier{PublicKeys: opts.DevicePublicKeys, State: state, Now: opts.Now}
	}
	uploads := &p.UploadService{App: app}
	(&device_wool.Service{App: app, Claims: claims, Uploads: uploads, State: state, RequireDeviceRegistry: opts.RequireDeviceRegistry}).Register(g)
	device_camera.Register(g, app)
	auth.RegisterFeedback(g, uploads)
	if opts.EnableAdminAPI {
		admin.Register(router, app, state, uploads, opts.CodeSender)
	}
}
