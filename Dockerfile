FROM alpine:latest

# Install FreeRADIUS and required modules
# freeradius-eap is required for EAP-TLS
# bash is required for our setup script
RUN apk add --no-cache \
    freeradius \
    freeradius-eap \
    freeradius-utils \
    bash \
    sed

# Create directory for mounted certificates
RUN mkdir -p /etc/raddb/certs/live && \
    chown -R root:radius /etc/raddb/certs

# Copy the setup script
COPY radius-setup.sh /usr/local/bin/radius-setup.sh
RUN chmod +x /usr/local/bin/radius-setup.sh

# Expose ports (internal)
# UDP 1812: Authentication
# UDP 1813: Accounting
# TCP 2083: RadSec
EXPOSE 1812/udp 1813/udp 2083/tcp

# Use the setup script as the entrypoint
ENTRYPOINT ["/usr/local/bin/radius-setup.sh"]
