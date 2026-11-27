# Highly Available, Scalable Web Application on AWS

Cloud Computing Practical Project 02: a web application deployed on Amazon EC2 behind an Application Load Balancer, with EC2 Auto Scaling across two Availability Zones.

> Full write-up: [docs/REPORT.md](docs/REPORT.md) · Deployment steps: [infrastructure/RUNBOOK.md](infrastructure/RUNBOOK.md) · Tests: [docs/TESTING.md](docs/TESTING.md)

## 1. Project overview
NimbusTech's web app outgrew a single server. This project moves it to AWS with no single point of failure: an internet-facing **Application Load Balancer** spreads traffic across **EC2** instances in **two Availability Zones**, and an **Auto Scaling group** keeps 2 to 4 instances running based on CPU load, replacing any that fail. App servers sit in private subnets. Only the load balancer is public, and SSH goes through a locked-down bastion host.

**Request path:** Internet users → Application Load Balancer → EC2 Auto Scaling group → EC2 application instances

## 2. Architecture diagram
![Architecture](docs/architecture.png)

Source: [`docs/architecture.svg`](docs/architecture.svg)

## 3. AWS services used
| Service | Purpose |
|---|---|
| Amazon VPC | Isolated network with public and private subnets in 2 AZs |
| Amazon EC2 | Application servers and the SSH bastion host |
| Application Load Balancer | Distributes HTTP traffic across healthy instances |
| EC2 Auto Scaling | Keeps 2 to 4 instances running based on CPU |
| NAT Gateway | Outbound internet for private instances (package installs) |
| Amazon CloudWatch | Metrics, alarms and scaling triggers |
| IAM | Instance role with least-privilege permissions |

## 4. Application
The site lives in [`app/`](app/): Home, About, Services and Contact sections, responsive navigation, and a banner showing the **instance ID, Availability Zone, private IP and instance type** of the server that answered the request.

Every instance gets an identical copy at boot through [`scripts/user-data.sh`](scripts/user-data.sh), which:
1. installs Apache (`httpd`) and `stress-ng` (for the scaling demo),
2. reads the instance identity from the metadata service (IMDSv2),
3. writes the app files and stamps the identity into the page,
4. creates a `/health` endpoint for the load balancer health check,
5. disables browser caching so refreshing shows traffic moving between servers.

To change the app, edit `app/` and run `bash scripts/build-user-data.sh` to regenerate the user data.

## 5. Infrastructure configuration summary
| Component | Configuration |
|---|---|
| Region / AZs | One region, 2 AZs |
| VPC | `10.0.0.0/16` |
| AMI / instance type | Amazon Linux 2023, `t3.micro` |
| Launch template | `nimbus-ha-lt`: user data, `app-sg`, IAM instance profile, IMDSv2 required, detailed monitoring |
| Load balancer | `nimbus-ha-alb`, internet-facing, HTTP :80 |
| Target group | `nimbus-ha-tg`, health check `/health` |
| Auto Scaling group | `nimbus-ha-asg`, 2 / 2 / 4, private subnets in 2 AZs |
| Monitoring | CloudWatch dashboard `nimbus-ha-dashboard` |
| Infrastructure as Code | [`infrastructure/cloudformation.yaml`](infrastructure/cloudformation.yaml) builds the whole stack |

## 6. Network design
| Subnet | CIDR | AZ | Route `0.0.0.0/0` → | Contains |
|---|---|---|---|---|
| Public A | `10.0.1.0/24` | A | Internet Gateway | ALB node, NAT gateway |
| Public B | `10.0.2.0/24` | B | Internet Gateway | ALB node, bastion host |
| Private A | `10.0.11.0/24` | A | NAT gateway | App instances |
| Private B | `10.0.12.0/24` | B | NAT gateway | App instances |

Private instances have no public IP. They reach the internet outbound only (for package installs) through a single NAT gateway, which is a deliberate cost trade-off explained in the report.

## 7. Security configuration
| Security group | Inbound | Source |
|---|---|---|
| `nimbus-ha-alb-sg` | HTTP 80 | `0.0.0.0/0` |
| `nimbus-ha-bastion-sg` | SSH 22 | Admin IP `/32` only |
| `nimbus-ha-app-sg` | HTTP 80 | `nimbus-ha-alb-sg` only |
| `nimbus-ha-app-sg` | SSH 22 | `nimbus-ha-bastion-sg` only |

- No instance port is open to the internet, and port 22 is never open to `0.0.0.0/0`.
- Instances use the IAM role `nimbus-ha-app-role` (least privilege). No access keys are stored anywhere.
- IMDSv2 is enforced. Key files are excluded by `.gitignore`.

![ALB SG](docs/screenshots/03-sg-alb.png)
![Bastion SG](docs/screenshots/04-sg-bastion.png)
![App SG](docs/screenshots/05-sg-app.png)

## 8. Load balancer configuration
- Internet-facing ALB in both public subnets, security group `alb-sg`
- Listener HTTP :80 → forward to `nimbus-ha-tg`
- Health check `GET /health`: interval 15 s, timeout 5 s, healthy 2, unhealthy 2, success code 200
- Deregistration delay 30 s

![Targets healthy](docs/screenshots/13-targets-healthy.png)

## 9. Auto Scaling configuration
| Setting | Value |
|---|---|
| Min / desired / max | 2 / 2 / 4 |
| Subnets | Private A + Private B |
| Health checks | EC2 + ELB, grace period 120 s |
| Scaling policy | Target tracking, average CPU = **50%** |
| Instance warm-up | 120 s |
| Scale-out trigger | CPU > 50% for 3 × 1-min datapoints |
| Scale-in trigger | CPU < ~45% for 15 × 1-min datapoints |

![ASG](docs/screenshots/10-asg-details.png)

## 10. Testing and screenshots
The full procedure and expected results are in [docs/TESTING.md](docs/TESTING.md), and the results are in [the report, section 4](docs/REPORT.md#4-testing-and-validation).

| Instance in AZ A | Instance in AZ B |
|---|---|
| ![](docs/screenshots/14-app-instance-a.png) | ![](docs/screenshots/15-app-instance-b.png) |

![Traffic distribution](docs/screenshots/18-traffic-distribution.png)
![Scale-out](docs/screenshots/20-scale-out-activity.png)
![Scale-in](docs/screenshots/24-scale-in-activity.png)

## 11. Monitoring evidence
![Dashboard](docs/screenshots/25-dashboard-scaling.png)
![Unhealthy target](docs/screenshots/26-target-unhealthy.png)
![Replacement](docs/screenshots/29-asg-replace-unhealthy.png)

## 12. Challenges and solutions
See [report section 7](docs/REPORT.md#7-challenges-and-solutions). Simulated failures and their resolutions are in [section 5](docs/REPORT.md#5-simulated-failures-and-resolutions).

## 13. Lessons learned
See [report section 8](docs/REPORT.md#8-lessons-learned).

## 14. Cost considerations
The environment costs roughly **$0.13/hour (about $3/day)** in us-east-1. The NAT gateway is the largest item. Costs are kept down with a single NAT gateway, small burstable instances, a max of 4 instances, automatic scale-in, and full teardown after testing (one click with CloudFormation). See [report section 6](docs/REPORT.md#6-performance-and-cost-considerations).

## Repository layout
```
app/                 Website source (HTML, CSS)
scripts/             EC2 user data and its build script
infrastructure/      CloudFormation template and deployment runbook
docs/                Architecture diagram, report, testing checklist, screenshots
```
