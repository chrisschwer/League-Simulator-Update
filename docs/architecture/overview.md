# League Simulator Architecture Overview

High-level system architecture and design principles.

## System Architecture

```mermaid
graph TB
    subgraph "External Services"
        API[API-Football<br/>RapidAPI]
    end
    
    subgraph "Core Services"
        SIM[Rust Simulation Server<br/>localhost:8080]
        SCH[R Scheduler<br/>Cron-like Service]
    end
    
    subgraph "Data Layer"
        CSV[Team Data<br/>CSV Files]
        RDS[Simulation Results<br/>RDS Files]
        LOGS[Application Logs]
    end
    
    subgraph "Presentation Layer"
        SITE[Static Site<br/>33 HTML pages + assets]
        CADDY[Caddy<br/>fussball.csdatascience.de]
    end
    
    API -->|Match Data| SIM
    SCH -->|Triggers| SIM
    SIM -->|Read/Write| CSV
    SIM -->|Write| RDS
    SIM -->|Write| LOGS
    RDS -->|Read| SITE
    SITE -->|Serve| CADDY
```

## Core Components

### 1. League Simulator Engine

The heart of the system, built as a Rust REST server (`league-simulator-rust/`) called from R via HTTP.

**Key Features:**
- Monte Carlo simulations (10,000 iterations default)
- ELO-based match predictions
- Parallel processing via `rayon` work-stealing
- Memory-efficient data structures

**Technology Stack:**
- Rust for the simulation engine (`axum` HTTP server, `rayon` for parallelism)
- R 4.3+ for orchestration via `httr`/`jsonlite` REST client (`RCode/rust_integration.R`)
- The season transition gets its end-of-season ELOs from the same Rust engine, via `POST /league-details` (issue #146). It holds no ELO logic of its own: the pure-R `calculate_elo_update` was deleted in September 2026 because it ran a second, differently-calibrated home advantage (100 against the model's 40).

### 2. Scheduler Service

Automated scheduling system for regular updates.

**Schedule:**
- Active hours: 11:00 - 23:00 Berlin time
- Polling: every two minutes; a cheap live poll gates the expensive full
  fetch, so idle loops cost one request (see `update_all_leagues_loop.R`).
  The fixed update times listed here previously were retired with that gating.
- Early run: one full cycle at 00:30 (Ausblick/Hingucker fresh early in the day); skipped if the quota is exhausted or it already ran today (marker `.fruehlauf` in the site volume)
- Outside the window the scheduler otherwise sleeps until the next 11:00

**Features:**
- Timezone-aware scheduling
- Automatic retries on failure
- Graceful shutdown handling

### 3. Data Management

Efficient data storage and retrieval system.

**Data Types:**
- **Team Data**: CSV files with ELO ratings
- **Match Results**: Retrieved from API
- **Simulation Output**: RDS files for R efficiency
- **Logs**: Structured logging for debugging

### 4. Static Site

Self-contained HTML pages rendered by the scheduler after each
simulation cycle and served by Caddy — no application server, no Shiny
runtime. One page per active league (ten since the September 2026 league
expansion), plus the Regionalliga promotion page, Methodik and one ELO-Verlauf
page per league (#184), plus the Hingucker der Woche page and one Chancen page per league
(season outcomes over time, `RCode/chancen_verlauf.R`): 33 in total, with two-level navigation grouped by the
registry's `nav_group`. `ShinyApp/app.R` and the Shiny dependency were removed with the
relaunch; local preview is [`scripts/preview_site.R`](../../scripts/preview_site.R)
(render + open the printed path in a browser).

**Features:**
- HTML probability heatmaps (per-cell background colour, no PNGs)
- Final standings predictions
- A stale-data banner decided client-side from an embedded timestamp
- Mobile-responsive design

## Design Principles

### 1. Modularity

```
RCode/
├── Core Modules (simulation logic)
├── API Modules (external integrations)
├── Helper Modules (utilities)
└── Scheduler Modules (automation)
```

Each module has a single responsibility and clear interfaces.

### 2. Performance Optimization

- **Rust Engine**: ~100x speedup over the previous R/Rcpp implementation; called from R over HTTP at `localhost:8080`
- **Rayon Parallelism**: per-iteration work distributed across cores by Rust's work-stealing pool
- **Vectorized R Operations**: data prep on the R side stays in vector form before being marshalled to JSON
- **Caching**: ELO history reused across simulations within an update cycle

### 3. Fault Tolerance

```r
# Example: Resilient API calls
safe_api_call <- function(endpoint, max_retries = 3) {
  for (i in 1:max_retries) {
    result <- tryCatch({
      httr::GET(endpoint)
    }, error = function(e) NULL)
    
    if (!is.null(result) && result$status_code == 200) {
      return(result)
    }
    Sys.sleep(2^i)  # Exponential backoff
  }
  stop("API call failed after retries")
}
```

### 4. Scalability

- **Horizontal Scaling**: Multiple simulator instances
- **Vertical Scaling**: Leverage more CPU cores
- **Data Partitioning**: Process leagues independently

## Data Flow

### 1. Input Phase

```mermaid
sequenceDiagram
    participant Scheduler
    participant API
    participant Simulator
    participant Storage
    
    Scheduler->>Simulator: Trigger update
    Simulator->>API: Request match data
    API-->>Simulator: Return results
    Simulator->>Storage: Load team data
    Storage-->>Simulator: Return ELO ratings
```

### 2. Processing Phase

```mermaid
graph LR
    A[Match Results] --> B[ELO Update]
    B --> C[Current Standings]
    C --> D[Monte Carlo Engine]
    D --> E[10,000 Simulations]
    E --> F[Probability Matrix]
    F --> G[Save Results]
```

### 3. Output Phase

```mermaid
graph LR
    A[RDS File] --> B[generate_static_site]
    B --> C[33 HTML Pages + assets]
    C --> D[Caddy]
    D --> E[User Browser]
```

## Technology Stack

### Backend

| Component | Technology | Purpose |
|-----------|------------|---------|
| Simulation Engine | Rust (`axum`, `rayon`) | Monte Carlo simulations over HTTP |
| Orchestration | R 4.3+ | Scheduler, API ingestion, result transforms |
| API Client | httr / jsonlite | HTTP requests (api-football and Rust seam) |
| Data Processing | dplyr, tidyr | Data manipulation |
| Scheduling | bespoke loop in `updateScheduler.R` | Time-based execution |

### Frontend

| Component | Technology | Purpose |
|-----------|------------|---------|
| Site generation | `htmltools` (R) | Renders 4 static HTML pages per cycle |
| Visualization | Plain HTML tables | Per-cell background colour as heatmap, no PNGs |
| Web server | Caddy | Serves the static site from a shared volume |
| Styling | Hand-written CSS (`assets/site.css`) | UI styling, web fonts, favicon |

### Infrastructure

| Component | Technology | Purpose |
|-----------|------------|---------|
| Containerization | Docker | Application packaging |
| Orchestration | Docker Compose | Multi-container apps |
| CI/CD | GitHub Actions | Automation |
| Monitoring | Custom R metrics | Performance tracking |

## Security Architecture

### API Security

```r
# Secure API key handling
get_api_key <- function() {
  key <- Sys.getenv("RAPIDAPI_KEY")
  if (key == "") {
    stop("API key not found in environment")
  }
  return(key)
}
```

### Data Security

- Environment variables for secrets
- Read-only volume mounts
- Principle of least privilege
- No hardcoded credentials

### Network Security

> **Historischer Kontext (2026-05-02):** Dieses Diagramm zeigt den verworfenen Microservices-Entwurf mit Load Balancer und mehreren Shiny-App-Instanzen (siehe git-Tag `pre-deployment-cleanup-2026-05-02`). Es ist **nicht** die aktuelle oder geplante Architektur — siehe `docs/deployment/README.md` für den tatsächlichen Stand (ein einziger Container).

```mermaid
graph TB
    Internet -->|HTTPS| LB[Load Balancer]
    LB -->|HTTP| Shiny1[Shiny App 1]
    LB -->|HTTP| Shiny2[Shiny App 2]
    
    subgraph "Private Network"
        Shiny1 --> Data[Shared Storage]
        Shiny2 --> Data
        Simulator[League Simulator] --> Data
        Simulator -->|HTTPS| API[External API]
    end
```

## Performance Characteristics

### Simulation Performance

Gemessen 2026-09-07 auf einem Entwicklerrechner, 18 Teams, vollstaendiger
Spielplan ohne gespielte Partien (der teuerste Fall — jedes Spiel muss simuliert
werden):

| Metric | Value | Notes |
|--------|-------|-------|
| 10,000 iterations | **~42 ms** | eine Liga, komplette Wahrscheinlichkeitsmatrix |
| 50,000 iterations | ~218 ms | skaliert linear |
| Single simulation | ~4 µs | eine Saison, abgeleitet |
| HTTP + JSON overhead | ~20 ms | R-seitig, unabhaengig von der Iterationszahl |
| CPU usage | 100% (multi-core) | rayon work-stealing |

Zehn Ligen kosten damit rund **0,5 Sekunden** Rechenzeit je Zyklus. Die Laufzeit
eines Update-Zyklus wird vollstaendig von den API-Abrufen bestimmt, nicht von der
Simulation; Optimierungsaufwand an der Engine lohnt nicht.

> Hier standen bis 2026-09-07 „~8–10 Minuten" fuer 10.000 Iterationen und „~50 ms"
> fuer eine Saison. Das waren Werte der R/Rcpp-Implementierung vor der
> Rust-Migration — rund Faktor 14.000 daneben. Wer damit plant, dimensioniert
> Zeitfenster und Ligazahl falsch.

### API Performance

| Endpoint | Response Time | Rate Limit |
|----------|---------------|------------|
| Team data | ~500ms | siehe unten |
| Match results | ~1s | siehe unten |
| League standings | ~800ms | siehe unten |

Das Limit gilt nicht je Endpunkt, sondern fuer den Zugang insgesamt: Pro-Plan mit
**7.500 Requests/Tag** und **300/Minute** (CLAUDE.md, „Current Status"). Die frueher
hier genannten „100/hour" trafen auf keinen der Endpunkte zu.

## Deployment Architecture

### Development

```
Local Machine
├── Docker Compose
├── Hot reload enabled
├── Debug logging
└── Mock data available
```

### Production

> **Historischer Kontext (2026-05-02):** Dieses Diagramm zeigt den verworfenen Microservices-Entwurf mit Kubernetes-Cluster, Shiny-Pods, Redis und PostgreSQL (siehe git-Tag `pre-deployment-cleanup-2026-05-02`). Es ist **nicht** die aktuelle oder geplante Architektur — siehe `docs/deployment/README.md` für den tatsächlichen Stand (ein einziger Container, kein Kubernetes, keine Datenbank).

```
Cloud Provider
├── Kubernetes Cluster
│   ├── League Simulator Pods
│   ├── Shiny App Pods
│   └── Redis Cache
├── PostgreSQL Database
├── S3-compatible Storage
└── CDN for Static Assets
```

## Monitoring and Observability

### Metrics Collection

```r
# Application metrics
list(
  simulations_total = counter,
  simulation_duration_seconds = histogram,
  api_requests_total = counter,
  api_errors_total = counter,
  elo_updates_total = counter
)
```

### Log Aggregation

```
Application Logs → File System → Log Shipper → Central Log Store
                                                  ↓
                                            Log Analysis
```

### Health Checks

```r
# Health check endpoint
health_check <- function() {
  checks <- list(
    api = test_api_connection(),
    data = file.exists("RCode/TeamList_2026.csv"),
    write = can_write_results()
  )
  
  list(
    status = all(unlist(checks)),
    checks = checks,
    timestamp = Sys.time()
  )
}
```

## Future Architecture Considerations

### Microservices Migration

> **Historical context (2026-05-02):** A microservices split was attempted (see git tag `pre-deployment-cleanup-2026-05-02` for the full multi-Dockerfile + `k8s/` tree) and reverted in favor of a single integrated container that runs the Rust simulation engine and the R scheduler in one process group. The diagram below documents the rejected design; it is **not** the current or planned architecture. See `docs/deployment/README.md` for what's actually deployed.

```mermaid
graph TB
    GW[API Gateway] --> SIM[Simulation Service]
    GW --> DATA[Data Service]
    GW --> WEB[Web Service]
    
    SIM --> MQ[Message Queue]
    MQ --> WORKER1[Worker 1]
    MQ --> WORKER2[Worker 2]
    MQ --> WORKER3[Worker 3]
    
    WORKER1 --> CACHE[Redis Cache]
    WORKER2 --> CACHE
    WORKER3 --> CACHE
    
    DATA --> DB[(PostgreSQL)]
    WEB --> CACHE
```

### Event-Driven Architecture

- Publish match results to event stream
- Trigger simulations on events
- Real-time updates via WebSockets
- Async processing for better scalability

## Related Documentation

- [Microservices Design](microservices.md)
- [Data Flow Details](data-flow.md)
- [API Reference](api-reference.md)
- [Performance Tuning](../troubleshooting/performance.md)