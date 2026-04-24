#!/bin/bash
set -e

# Configuration Paths
RADDB="/etc/raddb"
CERTS_DIR="/etc/raddb/certs"
MOUNTED_CERTS="/etc/raddb/certs/live"

SETUP_FLAG="${RADDB}/.setup_done"

if [ ! -f "$SETUP_FLAG" ]; then
    echo "Starting FreeRADIUS configuration..."

# 1. Combine Trusted Certificates
# Concatenate all .crt files from the trusted folder into one file
echo "Combining trusted certificates..."
mkdir -p ${CERTS_DIR}
if [ -d "${MOUNTED_CERTS}/trusted" ]; then
    cat ${MOUNTED_CERTS}/trusted/*.crt > ${CERTS_DIR}/trusted_cas.pem
    echo "Trusted certificates combined into ${CERTS_DIR}/trusted_cas.pem"
else
    echo "Warning: ${MOUNTED_CERTS}/trusted not found. Skipping certificate combination."
fi

# Link main certificates
if [ -f "${MOUNTED_CERTS}/Freeradius.crt" ] && [ -f "${MOUNTED_CERTS}/Freeradius.key" ]; then
    ln -sf ${MOUNTED_CERTS}/Freeradius.crt ${CERTS_DIR}/Freeradius_crt.pem
    ln -sf ${MOUNTED_CERTS}/Freeradius.key ${CERTS_DIR}/Freeradius_prv.pem
    echo "Main certificates linked."
else
    echo "Warning: Main certificates not found in ${MOUNTED_CERTS}."
fi

# 2. Configure the RADIUS Client (NAS)
echo "Configuring RADIUS clients..."
cat >> ${RADDB}/clients.conf <<EOF

client global_anywhere {
    ipaddr = 0.0.0.0/0
    secret = ${RADIUS_SECRET:-Yg6hhfyh6hdcV4fd9Kj5dg}
}
EOF

# 3. Lock EAP to TLS Only
echo "Configuring EAP for TLS-only..."
EAP_CONF="${RADDB}/mods-available/eap"
sed -i 's/default_eap_type = md5/default_eap_type = tls/' ${EAP_CONF}
# Update CA file and cert paths in EAP module
sed -i "s|ca_file = .*|ca_file = ${CERTS_DIR}/trusted_cas.pem|" ${EAP_CONF}
sed -i "s|private_key_file = .*|private_key_file = ${CERTS_DIR}/Freeradius_prv.pem|" ${EAP_CONF}
sed -i "s|certificate_file = .*|certificate_file = ${CERTS_DIR}/Freeradius_crt.pem|" ${EAP_CONF}
# Comment out DH file as it's not needed and causes errors if missing
sed -i 's/^[[:space:]]*dh_file = /# dh_file = /' ${EAP_CONF}

# Comment out other EAP types to ensure they are not used
# Using a block comment approach or individual seds
for type in md5 gtc ttls peap mschapv2; do
    # This is a bit complex with sed, we'll just use a marker or simple sed if possible
    # For Alpine's default eap config, these are usually in their own blocks.
    # We will comment out the opening of the block and the contents if we can find them.
    # A simpler way is to comment out the lines that enable them.
    sed -i "/^[[:space:]]*$type[[:space:]]*{/,/^[[:space:]] *}/ s/^/#/" ${EAP_CONF}
done

# 4. Disable Unnecessary Modules and Virtual Servers
echo "Disabling unnecessary modules and sites..."
# Virtual Servers
rm -f ${RADDB}/sites-enabled/inner-tunnel

# Modules
for mod in chap mschap pap digest ntlm_auth unix passwd radutmp sradutmp; do
    rm -f ${RADDB}/mods-enabled/$mod
done

# 5. Clean up the default Site Configuration
echo "Cleaning up default site configuration..."
DEFAULT_SITE="${RADDB}/sites-available/default"

# Comment out references to legacy modules in all sections
for mod in chap mschap digest pap unix radutmp sradutmp; do
    sed -i "/^[[:space:]]*$mod/ s/^/#/" ${DEFAULT_SITE}
done

# Comment out Auth-Type blocks in authenticate section
# This matches lines like "Auth-Type PAP {" and subsequent lines until "}"
sed -i '/Auth-Type PAP[[:space:]]*{/,/}/ s/^/#/' ${DEFAULT_SITE}
sed -i '/Auth-Type CHAP[[:space:]]*{/,/}/ s/^/#/' ${DEFAULT_SITE}
sed -i '/Auth-Type MS-CHAP[[:space:]]*{/,/}/ s/^/#/' ${DEFAULT_SITE}

# 6. Enable and Configure RadSec (TLS Virtual Server)
echo "Enabling RadSec (TLS virtual server)..."
ln -sf ${RADDB}/sites-available/tls ${RADDB}/sites-enabled/tls

TLS_SITE="${RADDB}/sites-available/tls"
# Ensure it listens on port 2083
sed -i 's/port = .*/port = 2083/' ${TLS_SITE}

# Update certificate paths in TLS site config
sed -i "s|private_key_file = .*|private_key_file = ${CERTS_DIR}/Freeradius_prv.pem|" ${TLS_SITE}
sed -i "s|certificate_file = .*|certificate_file = ${CERTS_DIR}/Freeradius_crt.pem|" ${TLS_SITE}
sed -i "s|ca_file = .*|ca_file = ${CERTS_DIR}/trusted_cas.pem|" ${TLS_SITE}
# Comment out DH file as it's not needed and causes errors if missing
sed -i 's/^[[:space:]]*dh_file = /# dh_file = /' ${TLS_SITE}

# Add radsec client to TLS site (RadSec)
# We append a clients block. 
if ! grep -q "client radsec_anywhere" ${TLS_SITE}; then
cat >> ${TLS_SITE} <<EOF

clients radsec {
    client radsec_anywhere {
        ipaddr = *
        proto = tls
        secret = radsec
    }
}
EOF
fi

# Ensure permissions
# Skip read-only mounted certs folder to avoid errors
chown -R root:radius ${RADDB} 2>/dev/null || true
chmod -R 750 ${RADDB} 2>/dev/null || true

# Ensure log directory exists and is writable by the radius user
mkdir -p /var/log/radius/radacct
chown -R radius:radius /var/log/radius
chmod -R 755 /var/log/radius

# Fix for generated certificates (not the mounted ones)
chmod 640 ${CERTS_DIR}/*.pem 2>/dev/null || true

    touch "$SETUP_FLAG"
    echo "Configuration complete."
else
    echo "FreeRADIUS configuration already applied. Skipping setup."
fi

# Apply Logging Preferences (runs every startup)
RADIUSD_CONF="${RADDB}/radiusd.conf"
if [ "${LOG_REQUESTS}" = "true" ]; then
    echo "Enabling detailed request logging..."
    sed -i 's/^[[:space:]]*auth = .*/        auth = yes/' ${RADIUSD_CONF}
    sed -i 's/^[[:space:]]*auth_badpass = .*/        auth_badpass = yes/' ${RADIUSD_CONF}
    sed -i 's/^[[:space:]]*auth_goodpass = .*/        auth_goodpass = yes/' ${RADIUSD_CONF}
else
    echo "Disabling detailed request logging..."
    sed -i 's/^[[:space:]]*auth = .*/        auth = no/' ${RADIUSD_CONF}
    sed -i 's/^[[:space:]]*auth_badpass = .*/        auth_badpass = no/' ${RADIUSD_CONF}
    sed -i 's/^[[:space:]]*auth_goodpass = .*/        auth_goodpass = no/' ${RADIUSD_CONF}
fi

# Start FreeRADIUS in multi-threaded foreground mode as requested
# radiusd -fxx -l stdout
exec /usr/sbin/radiusd -f -l stdout
