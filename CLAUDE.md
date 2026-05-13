# deploy - IMCP Microservices Project

## Environment

- **Host**: Windows 10 IoT Enterprise LTSC 2021
- **WSL**: Ubuntu 24.04.4 LTS (Noble Numbat), WSL2
- **Runtime**: Docker & Docker Compose (runs inside WSL)
- **Stack**: Java Spring Boot microservices

## Path Mapping

| Context      | Path                                    |
|--------------|-----------------------------------------|
| Windows      | `C:\Users\sjw\Desktop\deploy`           |
| WSL (Linux)  | `/mnt/c/Users/sjw/Desktop/deploy`       |

## Project Structure

```
deploy/
├── deploy.sh                # One-click deployment script
├── 0.install_docker/        # Docker offline install packages + guide
├── 1.base_images_import/    # Base Docker images import
├── 2.base_infrastructure/   # MySQL + shared infrastructure
│   ├── .env                 # Compose variable substitution
│   ├── docker-compose.yaml
│   ├── env/                 # Service env files (mysql, redis, nacos, mssql, rustfs)
│   ├── mysql_init/          # Nacos DB schema
│   ├── nginx_conf/          # Nginx config templates
│   └── redis/               # Redis config
├── 4.nacos_configs/         # Nacos config import/export tools
│   ├── import.sh             #   Batch import configs to Nacos
│   ├── export.sh             #   Backup configs from Nacos
│   └── configs/              #   Configuration files (*.yaml)
├── 3.backend/               # Main backend services
│   ├── build/
│   │   ├── gateway-service/
│   │   ├── system-service/
│   │   ├── trans-service/      # Transport/delivery service
│   │   ├── external-service/   # External API service
│   │   ├── xxl-job-admin-service/
│   │   └── xxl-job-exec-service/
│   ├── env/               # Spring & xxl-admin env files
│   └── docker-compose.yaml
└── .claude/               # Claude Code project settings
```

## Services

| Service            | Port  | Description          |
|--------------------|-------|----------------------|
| gateway-service    | 8081  | API gateway (public) |
| system-service     | 8082  | System management    |
| trans-service      | 8083  | Transport/delivery   |
| external-service   | 8086  | External API bridge  |
| xxl-job-admin      | 9969  | Job scheduler admin  |
| xxl-job-exec       | 9989  | Job executor         |

## One-Click Deploy

`deploy.sh` provides a full one-click deployment. Run it inside WSL:

```bash
# Full deployment (all phases)
bash /mnt/c/Users/sjw/Desktop/deploy/deploy.sh

# Full deployment with auto-build from source
BACKEND_SOURCE=~/imcp-backend FRONTEND_SOURCE=~/imcp-web bash /mnt/c/Users/sjw/Desktop/deploy/deploy.sh

# Partial deploy (e.g. redeploy backend only)
bash deploy.sh --skip-infra --skip-frontend

# Skip phases
bash deploy.sh --skip-docker --skip-infra --skip-backend --skip-frontend
```

The script runs through 8 phases:
0. Pre-flight checks (Docker, ports, environment)
1. Docker installation (offline .deb or online install)
2. Host setup (/opt/nginx, /logs directories, nginx config)
3. Base images (offline load or online pull)
4. Infrastructure start (MySQL, Redis, Nacos, MSSQL, RustFS, Nginx)
5. Backend build (JAR check → Maven build → Docker build)
6. Backend start (all 6 microservices)
7. Frontend deploy (npm build → copy to /opt/nginx/html → nginx reload)
8. Verification (health checks on all services)

## WSL Commands

All WSL commands must be prefixed with `MSYS_NO_PATHCONV=1` to prevent Git Bash from mangling Linux paths.

### Docker Compose (Manual)

```bash
# Start infrastructure
MSYS_NO_PATHCONV=1 wsl docker compose -f /mnt/c/Users/sjw/Desktop/deploy/2.base_infrastructure/docker-compose.yaml up -d

# Start backend services
MSYS_NO_PATHCONV=1 wsl docker compose -f /mnt/c/Users/sjw/Desktop/deploy/3.backend/docker-compose.yaml up -d

# View logs
MSYS_NO_PATHCONV=1 wsl docker compose -f /mnt/c/Users/sjw/Desktop/deploy/3.backend/docker-compose.yaml logs -f

# Stop all
MSYS_NO_PATHCONV=1 wsl docker compose -f /mnt/c/Users/sjw/Desktop/deploy/3.backend/docker-compose.yaml down
```

### General WSL

```bash
# Run any command in WSL
MSYS_NO_PATHCONV=1 wsl <linux-command>

# Interactive shell
wsl
```

### Health Checks

```bash
MSYS_NO_PATHCONV=1 wsl wget -qO- http://localhost:8081/actuator/health
MSYS_NO_PATHCONV=1 wsl wget -qO- http://localhost:9969/actuator/health
```
