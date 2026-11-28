# Deployment runbook

This runbook builds the whole environment. There are two ways to do it:

- **Option A, AWS Console (recommended for the assignment).** You build every piece by hand, which is what the brief asks you to demonstrate, and you can take screenshots as you go. Allow about 2 hours.
- **Option B, CloudFormation (fast rebuild).** One template, [`cloudformation.yaml`](cloudformation.yaml), creates the identical environment in about 10 minutes. Use it if you need to rebuild quickly, or mention it in the report as Infrastructure as Code.

Do not run both at once, or you will pay for two NAT gateways and two load balancers.

**Pick one region and stay in it** (for example `us-east-1`, N. Virginia). Every step below happens in that region.

## Design at a glance

| Item | Value |
|---|---|
| VPC | `nimbus-ha-vpc`, `10.0.0.0/16` |
| Public subnets | `10.0.1.0/24` (AZ a), `10.0.2.0/24` (AZ b): ALB, NAT gateway, bastion |
| Private subnets | `10.0.11.0/24` (AZ a), `10.0.12.0/24` (AZ b): app instances |
| Outbound for private instances | 1 NAT gateway in public subnet a |
| AMI / type | Amazon Linux 2023, `t3.micro` (use `t2.micro` if your free tier says so) |
| Health check | `HTTP /health`, every 15 s, 2 healthy / 2 unhealthy, timeout 5 s |
| Auto Scaling | min 2, desired 2, max 4, target tracking at 50% average CPU, warm-up 120 s, grace 120 s |

Security groups:

| Group | Inbound rule | Source |
|---|---|---|
| `nimbus-ha-alb-sg` | HTTP 80 | `0.0.0.0/0` |
| `nimbus-ha-bastion-sg` | SSH 22 | **your IP only** (`x.x.x.x/32`) |
| `nimbus-ha-app-sg` | HTTP 80 | `nimbus-ha-alb-sg` |
| `nimbus-ha-app-sg` | SSH 22 | `nimbus-ha-bastion-sg` |

Find your IP by searching "what is my ip" and add `/32` to the end. If your IP changes (mobile data, new Wi-Fi), update the bastion rule.

## Before you start

1. **Create a key pair.** Go to EC2, then Key pairs, then Create key pair. Name it `nimbus-ha-key`, choose RSA and `.pem`. Keep the downloaded file safe and **never commit it to GitHub** (the repo's `.gitignore` already blocks `*.pem`).
2. **Set a billing alarm** (Billing, then Budgets, then a zero-spend or $10 budget). This is your safety net.

---

## Option A: AWS Console

Take the screenshot marked 📸 at each step. Save it into `docs/screenshots/` using the file name given.

### A1. VPC and subnets

1. Go to VPC, then Create VPC, and choose **"VPC and more"**. This wizard builds subnets, route tables, the IGW and NAT in one go.
2. Fill in:
   - Name tag auto-generation: `nimbus-ha`
   - IPv4 CIDR: `10.0.0.0/16`
   - Number of AZs: **2**
   - Public subnets: **2**, private subnets: **2**
   - Customize subnet CIDRs: public `10.0.1.0/24`, `10.0.2.0/24`; private `10.0.11.0/24`, `10.0.12.0/24`
   - NAT gateways: **In 1 AZ**
   - VPC endpoints: **None**
   - DNS hostnames and DNS resolution: both enabled
3. Click Create VPC and wait for all steps to go green.
4. 📸 `01-vpc-resource-map.png`: open the VPC and take the **Resource map** tab. It shows subnets, route tables, IGW and NAT in one picture.
5. Check the route tables:
   - The public route table has `0.0.0.0/0 → igw-...`
   - The private route table(s) have `0.0.0.0/0 → nat-...`
   - 📸 `02-route-tables.png`
6. Open each **public** subnet, then Actions, then Edit subnet settings, and tick **Enable auto-assign public IPv4 address**. The bastion needs this.

### A2. Security groups

In VPC, open Security groups and click Create security group. Pick `nimbus-ha-vpc` each time. Create them **in this order**, because later groups refer to earlier ones:

1. `nimbus-ha-alb-sg`: inbound HTTP 80 from Anywhere-IPv4.
2. `nimbus-ha-bastion-sg`: inbound SSH 22 from **My IP**.
3. `nimbus-ha-app-sg`: inbound HTTP 80 with source `nimbus-ha-alb-sg`, and SSH 22 with source `nimbus-ha-bastion-sg`. To pick a group as the source, start typing `sg-` or the name in the source box.

Leave outbound as the default (all traffic).

📸 `03-sg-alb.png`, `04-sg-bastion.png`, `05-sg-app.png`: one per group, showing the **Inbound rules** tab.

### A3. IAM role for the app instances

1. Go to IAM, then Roles, then Create role. Choose AWS service, then **EC2**.
2. Attach `AmazonSSMManagedInstanceCore` and `CloudWatchAgentServerPolicy`.
3. Name it `nimbus-ha-app-role`.

This gives the instances AWS permissions without any access keys stored on them. 📸 `06-iam-role.png`

### A4. Bastion host

1. Go to EC2, then Launch instance.
   - Name: `nimbus-ha-bastion`
   - AMI: Amazon Linux 2023
   - Type: `t3.micro`
   - Key pair: `nimbus-ha-key`
   - Network settings, then Edit: VPC `nimbus-ha-vpc`, **public subnet B** (the second AZ, as in the diagram), auto-assign public IP **Enable**, existing security group `nimbus-ha-bastion-sg`
2. Launch it and note its **public IP**.

### A5. Target group

1. Go to EC2, then Target groups, then Create target group.
   - Target type: **Instances**
   - Name: `nimbus-ha-tg`
   - Protocol HTTP, port 80, VPC `nimbus-ha-vpc`
   - Health check path: `/health`
   - Advanced health check settings: healthy threshold **2**, unhealthy threshold **2**, timeout **5**, interval **15**, success code **200**
2. Click Next. **Do not register any targets**, because the Auto Scaling group will do that. Then create it.
3. After creating, open the group, then Attributes, then Edit, and set Deregistration delay to **30** seconds. This makes scale-in demos faster.

### A6. Application Load Balancer

1. Go to EC2, then Load balancers, then Create, then **Application Load Balancer**.
   - Name: `nimbus-ha-alb`
   - Scheme: **Internet-facing**, IPv4
   - VPC: `nimbus-ha-vpc`. Mappings: tick both AZs and choose the **public** subnet in each.
   - Security group: remove `default` and choose `nimbus-ha-alb-sg`.
   - Listener: HTTP 80, forward to `nimbus-ha-tg`.
2. Create it, then copy its **DNS name**. 📸 `07-alb-details.png` (show DNS name, scheme, AZs) and `08-alb-listener.png`

### A7. Launch template

1. Go to EC2, then Launch templates, then Create launch template.
   - Name: `nimbus-ha-lt`. Tick **Provide guidance for EC2 Auto Scaling**.
   - AMI: Amazon Linux 2023 (x86_64)
   - Type: `t3.micro`
   - Key pair: `nimbus-ha-key`
   - Network settings: **do not choose a subnet**. Security group: `nimbus-ha-app-sg`.
   - Advanced details:
     - IAM instance profile: `nimbus-ha-app-role`
     - Detailed CloudWatch monitoring: **Enable** (1-minute metrics, so scaling reacts faster)
     - Metadata version: **V2 only (token required)**
     - User data: paste the **entire contents** of [`scripts/user-data.sh`](../scripts/user-data.sh)
2. Create it. 📸 `09-launch-template.png`

### A8. Auto Scaling group

1. Go to EC2, then Auto Scaling groups, then Create.
   - Name: `nimbus-ha-asg`, launch template `nimbus-ha-lt` (Latest)
   - Network: VPC `nimbus-ha-vpc`, choose **both private subnets**
   - Load balancing: **Attach to an existing load balancer**, then choose `nimbus-ha-tg`
   - Health checks: tick **Turn on Elastic Load Balancing health checks**. Grace period **120**.
   - Additional settings: tick **Enable group metrics collection within CloudWatch**. Default instance warm-up: **120** seconds.
   - Group size: desired **2**, min **2**, max **4**
   - Scaling: **Target tracking scaling policy**, metric **Average CPU utilization**, target value **50**, instance warm-up 120
   - Tags: `Name = nimbus-ha-app` (tick "tag new instances")
2. Create it. Within about 3 minutes, two instances launch, one in each AZ.
3. 📸 `10-asg-details.png` (capacity 2/2/4), `11-asg-instances.png` (Instance management tab showing 2 instances in **different AZs**), `12-scaling-policy.png`

### A9. Check it works

1. Open EC2, then Target groups, then `nimbus-ha-tg`, then Targets. Wait until both targets are **healthy**, which takes 1 to 3 minutes. 📸 `13-targets-healthy.png`
2. Open `http://<ALB DNS name>` in a browser. You should see the site with the blue "Served by" bar. Refresh several times: the instance ID and AZ should change. 📸 `14-app-instance-a.png` and `15-app-instance-b.png`

If targets stay unhealthy, see "Troubleshooting" below.

### A10. CloudWatch dashboard (monitoring evidence)

Go to CloudWatch, then Dashboards, then Create dashboard `nimbus-ha-dashboard`. Add these line widgets:

- EC2 → By Auto Scaling Group → `CPUUtilization` for `nimbus-ha-asg`
- Auto Scaling → Group metrics → `GroupInServiceInstances` and `GroupDesiredCapacity`
- ApplicationELB → Per AppELB, per TG → `HealthyHostCount` and `UnHealthyHostCount`
- ApplicationELB → Per AppELB → `RequestCount`, `HTTPCode_Target_5XX_Count`

> CloudWatch only lists a metric after it has data. `HTTPCode_Target_5XX_Count` and `HTTPCode_ELB_5XX_Count` won't appear until an error has happened. Add `RequestCount` now, and add the 5XX metrics after failure 3 in `docs/TESTING.md`, which produces 504 errors.

You'll screenshot this during testing.

---

## Option B: CloudFormation

1. Create the key pair (see "Before you start").
2. Go to CloudFormation, then Create stack, then **Upload a template file**, and choose `infrastructure/cloudformation.yaml`.
3. Stack name `nimbus-ha`. Parameters: `MyIpCidr` = your IP with `/32`, `KeyPairName` = `nimbus-ha-key`. Leave the rest as defaults.
4. On the last page, tick **"I acknowledge that AWS CloudFormation might create IAM resources with custom names"**, then Submit.
5. When the status shows `CREATE_COMPLETE` (about 8 to 10 minutes), open the **Outputs** tab. `WebsiteURL` is the app, and `BastionPublicIp` is the bastion.

The template creates exactly the resources in Option A, plus the CloudWatch dashboard.

---

## SSH access (through the bastion)

App instances have no public IP. You reach them by jumping through the bastion. Your key never needs to be copied onto the bastion.

**macOS / Linux / Windows PowerShell (OpenSSH):**

```bash
# once per terminal session: load the key into ssh-agent
ssh-add nimbus-ha-key.pem          # macOS/Linux: run chmod 400 nimbus-ha-key.pem first

# SSH to the bastion
ssh ec2-user@<BASTION_PUBLIC_IP>

# SSH straight to an app instance via the bastion (private IP from the EC2 console)
ssh -J ec2-user@<BASTION_PUBLIC_IP> ec2-user@<APP_PRIVATE_IP>
```

On Windows, start the agent first in an **admin** PowerShell: `Get-Service ssh-agent | Set-Service -StartupType Manual; Start-Service ssh-agent`.

Useful commands on an app instance:

```bash
sudo systemctl status httpd           # is the web server running?
curl -s localhost/health              # does the health check page answer?
sudo tail -n 50 /var/log/user-data.log   # did the boot script succeed?
```

---

## Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| Targets stuck **unhealthy** | `app-sg` doesn't allow port 80 from `alb-sg` | Fix the inbound rule source |
| Targets unhealthy, `Health checks failed with these codes: [404]` | Health check path wrong | Path must be `/health` |
| Targets unhealthy, user-data log shows `dnf` timeouts | Private subnets have no route to the NAT gateway | Private route table needs `0.0.0.0/0 → nat-...` |
| Browser shows **504 Gateway Timeout** | No healthy targets, or SG blocks ALB→instance | Check target health and `app-sg` |
| Browser shows **503** | Target group has no registered targets | ASG not attached to the target group |
| Instances keep launching and terminating | Grace period too short, or app failing to start | Raise grace period, check `/var/log/user-data.log` |
| SSH `Connection timed out` to bastion | Your IP changed | Update `bastion-sg` rule to your current IP |
| SSH `Permission denied (publickey)` | Wrong key, or the key isn't in the agent | `ssh-add` the `.pem`, use user `ec2-user` |
| Page always shows the same instance | Browser cache | Hard refresh, or use `curl` in a loop |

---

## Teardown (do this as soon as you've finished, or you keep paying)

The NAT gateway and ALB charge by the hour even with no traffic.

**If you used CloudFormation:** delete the `nimbus-ha` stack. Done.

**If you used the Console**, delete in this order:

1. Auto Scaling group `nimbus-ha-asg` (this terminates the app instances)
2. Load balancer `nimbus-ha-alb`, then target group `nimbus-ha-tg`
3. Bastion instance
4. NAT gateway (VPC → NAT gateways), wait until it shows *Deleted*, then **release the Elastic IP** (VPC → Elastic IPs)
5. Delete the VPC (this removes subnets, route tables, IGW and security groups)
6. Launch template, IAM role, CloudWatch dashboard

Finally, check **EC2 → Instances**, **VPC → NAT gateways** and **Elastic IPs** in your region are empty.
