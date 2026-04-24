# Hardened FreeRADIUS 3.0 (EAP-TLS & RadSec)

This guide outlines the implementation of a hardened FreeRADIUS 3.0 container on Alpine Linux, specifically optimized for **EAP-TLS** (Certificate-only authentication) and **RadSec** (RADIUS over TLS).

## 1. Architecture Overview
*   **Base OS:** Alpine Linux (minimal footprint).
*   **Primary Protocol:** EAP-TLS (Certificate-only authentication).
*   **RadSec Protocol:** RADIUS over TLS on TCP port 2083.
*   **Configuration:** Idempotent bash script (`radius-setup.sh`) that runs at container startup.
*   **Secrets Management:** Environment variables via a `.env` file.

---

## 2. File Structure
Ensure your project directory is organized as follows:

```text
.
├── .env                  # Environment variables (secrets) - IGNORED BY GIT
├── .env.example          # Template for environment variables
├── .gitignore            # Git exclusion rules
├── Dockerfile            # Container build instructions
├── docker-compose.yaml   # Service orchestration
├── radius-setup.sh       # Configuration & Entrypoint script
├── crt/                  # Your certificates - IGNORED BY GIT (Create manually)
│   ├── Freeradius.crt    # Main server certificate
│   ├── Freeradius.key    # Main server private key
│   └── trusted/          # Folder containing all trusted CA .crt files
└── logs/                 # Optional: Persistent logs
    └── radacct/          # RADIUS accounting logs (detail/daily files)
```

---

## 3. Implementation Details

### A. Environment Configuration (`.env`)
Stores sensitive information and toggles. Use `.env.example` as a template.
```bash
RADIUS_SECRET=YourComplexSecretHere
LOG_REQUESTS=true
```

### B. The Setup Script (`radius-setup.sh`)
This script performs critical hardening steps:
1.  **Idempotency:** Checks for a `.setup_done` flag to prevent redundant modifications.
2.  **Certificate Management:**
    *   Concatenates all `.crt` files in `./crt/trusted/` into `trusted_cas.pem`.
    *   Links main server certs to internal FreeRADIUS paths.
3.  **Hardening:**
    *   Disables legacy modules: `pap`, `chap`, `mschap`, `unix`, `radutmp`.
    *   Disables the `inner-tunnel` virtual server.
    *   Locks EAP to `tls` and disables insecure types (MD5, PEAP, TTLS).
4.  **RadSec Setup:**
    *   Enables the `tls` virtual server on TCP port 2083.
    *   Configures a `clients radsec` block for TLS-native connections.
5.  **Logging Toggle:** Dynamically manages `auth` logging based on the `LOG_REQUESTS` variable.

---

## 4. Operational Instructions

### Building and Starting
```bash
# 1. Prepare environment
cp .env.example .env

# 2. Create certificate directories (since crt/ is ignored by Git)
mkdir -p crt/trusted

# 3. Place your certificates
# - Copy your server cert to: crt/Freeradius.crt
# - Copy your server key to:  crt/Freeradius.key
# - Copy your CA certs to:    crt/trusted/

# 4. Start the stack
docker compose up -d --build
```

### Viewing Logs
```bash
docker compose logs -f
```

### Accounting Logs (`radacct`)
RADIUS accounting data is stored in the `detail` format within the container at `/var/log/radius/radacct/`.
*   **Optional Persistence:** If you want to keep accounting logs even after the container is destroyed, ensure the `./logs/radacct` volume is enabled in `docker-compose.yaml`.
*   **Format:** Logs are organized by client IP address and rotated daily.
*   **Permissions:** The `radius-setup.sh` script automatically handles the necessary permissions for the log directory.

### Updating Configuration
If you change `RADIUS_SECRET` or `LOG_REQUESTS`:
1.  Update the `.env` file.
2.  Restart the container: `docker compose restart freeradius`.
*(Note: Major changes to `radius-setup.sh` may require `docker compose down -v` to reset the setup flag).*

---

## 5. Git Workflow & Security

*   **Secrets:** The `.env` file is excluded via `.gitignore` to prevent leaking secrets.
*   **Certificates:** The entire `crt/` directory is ignored to ensure no keys or internal certificates are accidentally tracked in your repository. You must recreate this folder locally.
*   **Best Practice:** Always update `.env.example` if you introduce new environment variables so the setup remains reproducible for others.

---

## 6. Troubleshooting
*   **"Ignoring duplicate client":** Resolved by using distinct names for global (`global_anywhere`) and RadSec (`radsec_anywhere`) clients.
*   **"Unknown client":** For RadSec, ensure clients are defined within the `clients radsec { ... }` block inside the TLS virtual server.
*   **"Read-only file system":** The setup script is designed to bypass permission changes on the read-only mounted `crt/` volume.
