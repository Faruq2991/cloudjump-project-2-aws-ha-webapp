#!/bin/bash
# EC2 user data for the NimbusTech web app (Amazon Linux 2023).
# Generated from scripts/user-data.template.sh by scripts/build-user-data.sh.
# Do not edit user-data.sh by hand: edit app/ or the template, then rebuild.
set -euxo pipefail
exec > >(tee /var/log/user-data.log) 2>&1

# 1. Install the web server and the CPU load tool used for the scaling demo
dnf install -y httpd stress-ng

# 2. Read this instance's identity from the metadata service (IMDSv2)
TOKEN=$(curl -sX PUT "http://169.254.169.254/latest/api/token" -H "X-aws-ec2-metadata-token-ttl-seconds: 300")
md() { curl -s -H "X-aws-ec2-metadata-token: $TOKEN" "http://169.254.169.254/latest/meta-data/$1"; }
INSTANCE_ID=$(md instance-id)
AZ=$(md placement/availability-zone)
PRIVATE_IP=$(md local-ipv4)
INSTANCE_TYPE=$(md instance-type)

# 3. Write the application files
mkdir -p /var/www/html
cat > /var/www/html/index.html <<'EOF_INDEX'
__INDEX_HTML__
EOF_INDEX

cat > /var/www/html/styles.css <<'EOF_CSS'
__STYLES_CSS__
EOF_CSS

# 4. Stamp the instance identity into the page
sed -i -e "s/{{INSTANCE_ID}}/${INSTANCE_ID}/g" \
       -e "s/{{AZ}}/${AZ}/g" \
       -e "s/{{PRIVATE_IP}}/${PRIVATE_IP}/g" \
       -e "s/{{INSTANCE_TYPE}}/${INSTANCE_TYPE}/g" /var/www/html/index.html

# 5. Health check endpoint used by the ALB target group
echo "OK ${INSTANCE_ID}" > /var/www/html/health

# 6. Stop browsers caching the page, so refreshing shows load balancing
cat > /etc/httpd/conf.d/nocache.conf <<'EOF_CONF'
<IfModule mod_headers.c>
  Header set Cache-Control "no-store, no-cache, must-revalidate"
</IfModule>
EOF_CONF

# 7. Start the web server now and on every boot
systemctl enable --now httpd
