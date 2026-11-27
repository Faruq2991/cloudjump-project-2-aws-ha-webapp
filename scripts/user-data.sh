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
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>NimbusTech Solutions</title>
<link rel="stylesheet" href="styles.css">
</head>
<body>
<header class="nav">
  <div class="wrap nav-inner">
    <a href="#home" class="logo">Nimbus<span>Tech</span></a>
    <input type="checkbox" id="menu" aria-label="Toggle menu">
    <label for="menu" class="burger">&#9776;</label>
    <nav>
      <a href="#home">Home</a>
      <a href="#about">About</a>
      <a href="#services">Services</a>
      <a href="#contact">Contact</a>
    </nav>
  </div>
</header>

<div class="server-bar">
  <div class="wrap">
    Served by <strong>{{INSTANCE_ID}}</strong>
    <span>AZ: <strong>{{AZ}}</strong></span>
    <span>Private IP: <strong>{{PRIVATE_IP}}</strong></span>
    <span>Type: <strong>{{INSTANCE_TYPE}}</strong></span>
  </div>
</div>

<section id="home" class="hero">
  <div class="wrap">
    <h1>Cloud software that grows with your business</h1>
    <p>NimbusTech builds reliable online products for thousands of customers, hosted on infrastructure that stays up when traffic climbs.</p>
    <a href="#services" class="btn">Explore our services</a>
  </div>
</section>

<section id="about" class="wrap section">
  <h2>About us</h2>
  <p>Founded in 2019, NimbusTech helps small and medium businesses sell, support and manage customers online. Our platform now runs on Amazon Web Services across multiple Availability Zones, so a single server failure never takes our customers offline.</p>
  <div class="stats">
    <div><strong>99.9%</strong><span>Uptime target</span></div>
    <div><strong>2+</strong><span>Availability Zones</span></div>
    <div><strong>24/7</strong><span>Monitoring</span></div>
  </div>
</section>

<section id="services" class="section alt">
  <div class="wrap">
    <h2>Services &amp; products</h2>
    <div class="cards">
      <article><h3>Online storefront</h3><p>A fast, secure shop for your products with payments and inventory built in.</p></article>
      <article><h3>Customer portal</h3><p>Let customers track orders, manage accounts and get support in one place.</p></article>
      <article><h3>Business analytics</h3><p>Dashboards that show sales, traffic and customer trends in real time.</p></article>
    </div>
  </div>
</section>

<section id="contact" class="wrap section">
  <h2>Contact us</h2>
  <div class="contact">
    <div>
      <p><strong>Email:</strong> hello@nimbustech.example</p>
      <p><strong>Phone:</strong> +234 800 000 0000</p>
      <p><strong>Office:</strong> Lagos, Nigeria</p>
    </div>
    <form onsubmit="event.preventDefault();this.querySelector('p').hidden=false;this.reset();">
      <input type="text" placeholder="Your name" required>
      <input type="email" placeholder="Your email" required>
      <textarea rows="4" placeholder="Your message" required></textarea>
      <button class="btn" type="submit">Send message</button>
      <p class="ok" hidden>Thanks! This is a demo form, so no message was sent.</p>
    </form>
  </div>
</section>

<footer>
  <div class="wrap">&copy; 2026 NimbusTech Solutions. Deployed on Amazon EC2 behind an Application Load Balancer with EC2 Auto Scaling.</div>
</footer>
</body>
</html>
EOF_INDEX

cat > /var/www/html/styles.css <<'EOF_CSS'
*{box-sizing:border-box;margin:0;padding:0}
html{scroll-behavior:smooth}
body{font-family:system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;color:#1f2937;line-height:1.6;background:#fff}
.wrap{max-width:1080px;margin:0 auto;padding:0 20px}
a{color:inherit;text-decoration:none}
h2{font-size:1.8rem;margin-bottom:1rem;color:#0f172a}
.nav{position:sticky;top:0;background:#0f172a;color:#fff;z-index:10}
.nav-inner{display:flex;align-items:center;justify-content:space-between;height:60px}
.logo{font-weight:700;font-size:1.3rem}.logo span{color:#38bdf8}
nav a{margin-left:24px;opacity:.85}nav a:hover{opacity:1;color:#38bdf8}
#menu,.burger{display:none}
.server-bar{background:#e0f2fe;color:#075985;font-size:.9rem;padding:8px 0;border-bottom:1px solid #bae6fd}
.server-bar span{margin-left:18px}
.hero{background:linear-gradient(135deg,#0f172a,#1e3a8a);color:#fff;padding:90px 0}
.hero h1{font-size:2.6rem;max-width:700px;line-height:1.2}
.hero p{max-width:600px;margin:20px 0 30px;opacity:.9;font-size:1.1rem}
.btn{display:inline-block;background:#38bdf8;color:#0f172a;font-weight:600;padding:12px 24px;border:0;border-radius:6px;cursor:pointer;font-size:1rem}
.btn:hover{background:#7dd3fc}
.section{padding:70px 20px}.alt{background:#f1f5f9;padding:70px 0}
.stats{display:flex;gap:20px;margin-top:30px;flex-wrap:wrap}
.stats div{flex:1;min-width:150px;background:#f1f5f9;padding:20px;border-radius:8px;text-align:center}
.stats strong{display:block;font-size:1.8rem;color:#1e3a8a}
.cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(240px,1fr));gap:20px}
.cards article{background:#fff;padding:24px;border-radius:8px;box-shadow:0 2px 8px rgba(0,0,0,.06)}
.cards h3{margin-bottom:8px;color:#1e3a8a}
.contact{display:grid;grid-template-columns:1fr 1fr;gap:40px}
.contact p{margin-bottom:10px}
form{display:flex;flex-direction:column;gap:12px}
input,textarea{padding:10px;border:1px solid #cbd5e1;border-radius:6px;font:inherit}
.ok{color:#047857}
footer{background:#0f172a;color:#94a3b8;padding:24px 0;font-size:.9rem;text-align:center}
@media(max-width:720px){
 .burger{display:block;font-size:1.6rem;cursor:pointer}
 nav{display:none;position:absolute;top:60px;left:0;right:0;background:#0f172a;flex-direction:column;padding:10px 20px}
 nav a{margin:10px 0}
 #menu:checked~nav{display:flex}
 .hero{padding:60px 0}.hero h1{font-size:1.9rem}
 .server-bar span{display:block;margin-left:0}
 .contact{grid-template-columns:1fr}
}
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
