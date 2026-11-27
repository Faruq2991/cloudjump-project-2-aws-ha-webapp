# Technical Report: Designing and Deploying a Highly Available, Scalable Web Application on AWS

**Cloud Computing Practical Project 02**
**Author:** Faruq
**Date:** _[submission date]_
**Repository:** https://github.com/Faruq2991/cloudjump-project-2-aws-ha-webapp

> Placeholders in _[square brackets]_ are filled in from the test results recorded in `docs/TESTING.md`.

---

## 1. Executive summary

NimbusTech, a growing technology company, was suffering slow responses and outages as traffic grew on a single-server setup. This project moves its web application to AWS. The new design removes the single point of failure, spreads traffic across several servers, and adds or removes servers automatically as demand changes.

The solution uses three core services:

- **Amazon EC2** to run the application servers.
- **An Application Load Balancer (ALB)** to spread requests across healthy servers.
- **EC2 Auto Scaling** to keep between 2 and 4 servers running, depending on CPU load.

These run inside a custom VPC across two Availability Zones (AZs). The application servers sit in private subnets with no public IP addresses. Only the load balancer accepts traffic from the internet, and administrator SSH access goes through a bastion host restricted to a single IP address.

Testing showed that _[summary of results: traffic was distributed evenly across instances; the group scaled from 2 to N instances under load in X minutes and back to 2 in Y minutes; the site stayed available when an instance failed, and Auto Scaling replaced it in Z minutes]_.

## 2. Architecture

![Architecture diagram](architecture.png)

**Request flow:** Internet users → Internet Gateway → Application Load Balancer (public subnets, both AZs) → target group → EC2 instances in the Auto Scaling group (private subnets, both AZs).

**Administrative flow:** Administrator (single IP) → Internet Gateway → bastion host (public subnet) → SSH to app instances on their private IPs.

**Outbound flow:** Private instances → NAT gateway (public subnet) → Internet Gateway. This is used only to download packages at boot. No inbound connection can start from the internet to a private instance.

## 3. Implementation

### 3.1 Network design (Amazon VPC)

| Resource | Configuration | Reason |
|---|---|---|
| VPC | `10.0.0.0/16`, DNS hostnames on | Room for 256 /24 subnets; isolates the project from other workloads |
| Public subnet A / B | `10.0.1.0/24` / `10.0.2.0/24`, in different AZs | Hosts the only internet-facing parts: ALB, NAT gateway, bastion |
| Private subnet A / B | `10.0.11.0/24` / `10.0.12.0/24`, in different AZs | Hosts app servers, which are unreachable from the internet |
| Internet Gateway | Attached to the VPC | Gives the public subnets internet access |
| Public route table | `0.0.0.0/0 → IGW` | Makes the subnets "public" |
| NAT gateway | 1, in public subnet A, with an Elastic IP | Outbound-only internet for private instances (for `dnf install`) |
| Private route table | `0.0.0.0/0 → NAT gateway` | Private instances can reach out, but nothing can reach in |

**Public vs private subnets.** A subnet is public only because its route table sends `0.0.0.0/0` to an Internet Gateway. The load balancer has to be public so customers can reach it. The NAT gateway has to be public so it can forward outbound traffic. The bastion has to be public so the administrator can reach it. The application servers don't need to be reachable directly, so they go in private subnets. This shrinks the attack surface: even a misconfigured security group on an app server can't expose it to the internet, because it has no public IP and no inbound route.

### 3.2 Compute (Amazon EC2)

- **AMI:** Amazon Linux 2023. It's supported by AWS, comes with security updates, uses `dnf`, and needs no licence cost.
- **Instance type:** `t3.micro` (2 vCPU, 1 GiB RAM). That's enough for a static site and is free-tier eligible on many accounts. Burstable CPU suits spiky web traffic.
- **User data:** [`scripts/user-data.sh`](../scripts/user-data.sh) runs on first boot. It:
  1. installs Apache and `stress-ng`,
  2. reads the instance ID, AZ, private IP and instance type from the metadata service using **IMDSv2** (token required),
  3. writes the website and stamps that identity into a banner on the page,
  4. creates a `/health` endpoint for the load balancer,
  5. disables browser caching, so refreshing shows different servers.

  Because every instance runs the same script from the same launch template, every server is identical. That's essential when the load balancer can send any request to any server.
- **Launch template:** `nimbus-ha-lt` holds the AMI, instance type, key pair, security group, IAM instance profile, detailed monitoring and user data, so Auto Scaling can create identical servers on demand.

### 3.3 Application

The website (`app/`) is a responsive single-page site for "NimbusTech Solutions", with a navigation bar and Home, About, Services & Products, and Contact sections. Below 720 px wide, the navigation collapses into a menu button. A banner under the navigation shows **"Served by i-xxxx · AZ · Private IP · Type"**, so you can see which server handled each request.

### 3.4 Load balancing (Application Load Balancer)

| Setting | Value | Reason |
|---|---|---|
| Scheme | Internet-facing, in both public subnets | Users reach one DNS name; ALB nodes exist in both AZs |
| Listener | HTTP :80 → forward to `nimbus-ha-tg` | Single entry point for web traffic |
| Target group | Instance targets, HTTP :80 | ASG registers and deregisters instances automatically |
| Health check | `GET /health`, every 15 s, timeout 5 s, 2 healthy / 2 unhealthy, expects 200 | Detects a failed server in about 30 s and brings a recovered one back in about 30 s |
| Deregistration delay | 30 s | Lets in-flight requests finish, without slowing down scale-in |

The ALB only sends traffic to targets that pass health checks. It uses the round robin algorithm by default, and sticky sessions are off, so consecutive requests go to different servers.

### 3.5 Auto Scaling

| Setting | Value | Reason |
|---|---|---|
| Subnets | Private subnet A and B | Instances spread across 2 AZs |
| Min / desired / max | 2 / 2 / 4 | Never fewer than 2 (one per AZ) for availability; cap of 4 limits cost |
| Health check type | EC2 **and ELB** | An instance that's running but whose web server fails is still replaced |
| Health check grace period | 120 s | Gives user data time to install Apache before health checks count |
| Default instance warm-up | 120 s | New instances don't count toward the CPU average until they're ready, which stops over-scaling |
| Scaling policy | Target tracking, `ASGAverageCPUUtilization` = 50% | AWS creates and manages the alarms; capacity is adjusted to keep CPU near 50% |
| Group metrics | Enabled, 1-minute | Instance counts appear in CloudWatch for monitoring |
| Detailed monitoring | Enabled | 1-minute EC2 metrics, so scaling reacts faster |

**How the policy behaves.** Target tracking creates two CloudWatch alarms. **AlarmHigh** fires when average CPU stays above 50% for 3 consecutive 1-minute datapoints, and the group adds capacity in proportion to how far above target it is. **AlarmLow** fires when CPU stays below about 45% for 15 consecutive datapoints, and the group removes capacity. Scale-in is deliberately slower than scale-out. This avoids "flapping", where servers are removed and then immediately needed again. I chose target tracking over step scaling because it needs no manual threshold tuning and scales in automatically.

### 3.6 Security

| Control | Implementation |
|---|---|
| Only the ALB is public | `alb-sg` allows HTTP 80 from `0.0.0.0/0`. App instances have no public IP. |
| App servers accept web traffic only from the ALB | `app-sg` allows port 80 only from the **security group** `alb-sg`, not from an IP range. New ALB nodes are covered automatically. |
| SSH restricted | `bastion-sg` allows port 22 only from the administrator's IP (`/32`). `app-sg` allows port 22 only from `bastion-sg`. Port 22 isn't open to `0.0.0.0/0` anywhere. |
| No stored credentials | Instances use the IAM role `nimbus-ha-app-role` through an instance profile. No access keys exist in user data, the code or the repo. `.gitignore` blocks `*.pem` files. |
| Least privilege | The role has only `AmazonSSMManagedInstanceCore` (a fallback for managed access) and `CloudWatchAgentServerPolicy` (publishing metrics). It has no S3, EC2 or IAM rights. |
| Metadata protection | IMDSv2 is required on all instances, which blocks a class of SSRF attacks that steal role credentials. |
| Key handling | SSH uses `ssh-agent` with `ssh -J` (ProxyJump), so the private key is never copied onto the bastion. |

**Security groups as chained references.** Each security group trusts the one in front of it: internet → `alb-sg` → `app-sg`, and admin IP → `bastion-sg` → `app-sg`. This is tighter and easier to maintain than CIDR-based rules.

**Possible improvements for production:** HTTPS on the ALB with an ACM certificate, with HTTP redirected to HTTPS; AWS WAF in front of the ALB; replacing the bastion with SSM Session Manager, so no inbound port 22 is open at all; and VPC Flow Logs.

### 3.7 Monitoring

| What | Where |
|---|---|
| EC2 instance status checks | EC2 console, Status checks (system and instance) |
| Target health | Target group → Targets, and the `HealthyHostCount` / `UnHealthyHostCount` metrics |
| Auto Scaling activity | ASG → Activity history, and the `GroupInServiceInstances` / `GroupDesiredCapacity` metrics |
| CPU utilisation | `CPUUtilization` by Auto Scaling group (1-minute) |
| Errors | ALB `HTTPCode_ELB_5XX_Count` and `HTTPCode_Target_5XX_Count` |
| Boot problems | `/var/log/user-data.log` on each instance |

All of these are on the CloudWatch dashboard `nimbus-ha-dashboard`.

### 3.8 Infrastructure as Code

The whole environment is also defined in [`infrastructure/cloudformation.yaml`](../infrastructure/cloudformation.yaml), which passes `cfn-lint`. It can rebuild the environment identically in about 10 minutes, and remove it completely by deleting the stack. That reduces both configuration drift and the risk of forgotten, billable resources.

## 4. Testing and validation

The full procedure is in [`docs/TESTING.md`](TESTING.md). Results:

| Area | Test | Result | Evidence |
|---|---|---|---|
| Application | Site loads through the ALB DNS name | _[Pass]_ | `14` |
| Application | Navigation and responsive layout | _[Pass]_ | `16`, `17` |
| Application | Different instances serve requests | _[Pass: i-… (AZ a) and i-… (AZ b)]_ | `14`, `15` |
| Load balancer | Listener HTTP:80 forwards to target group | _[Pass]_ | `08` |
| Load balancer | Health checks pass | _[Pass: 2/2 healthy]_ | `13` |
| Load balancer | Distribution over 20 requests | _[e.g. 10 / 10]_ | `18` |
| Auto Scaling | Scale-out under CPU load | _[2 → N in X min]_ | `19`–`22` |
| Auto Scaling | Scale-in after load removed | _[N → 2 in Y min]_ | `23`–`25` |
| Auto Scaling | Unhealthy instance replaced | _[Pass, Z min]_ | `29` |
| Availability | Site up while one instance unhealthy | _[Pass]_ | `27`, `28` |
| Availability | Instances in two AZs | _[us-east-1a, us-east-1b]_ | `11` |
| Security | App instances have no public IP | _[Pass]_ | `34` |
| Security | Bastion only reachable on SSH from admin IP | _[Pass]_ | `35`, `36` |

### 4.1 Observed scaling behaviour

_[Describe the timeline from TESTING.md 3.1 and 3.2. For example: "`stress-ng` was started on both instances at 10:02. Average CPU reached ~100% within a minute. AlarmHigh entered ALARM at 10:05, and the group raised desired capacity from 2 to 4. The two new instances passed health checks at 10:08. With load now shared across 4 instances, average CPU fell to ~50%. Load stopped at 10:12. AlarmLow fired at 10:28, and the group scaled in to 3 and then to 2 by 10:35."]_

## 5. Simulated failures and resolutions

### Failure 1: Web server failure on one instance

- **Simulation:** `sudo systemctl stop httpd` on one instance.
- **Detection:** The target became **unhealthy** (`Target.FailedHealthChecks`) after about _[n]_ s, and `UnHealthyHostCount` rose to 1.
- **Impact:** None for users. The ALB sent all requests to the remaining healthy instance _[evidence: 20/20 responses from i-…]_.
- **Resolution:** Automatic. Because the ASG uses ELB health checks, it marked the instance unhealthy, terminated it and launched a replacement, which was healthy after _[n]_ minutes.
- **Lesson:** EC2 status checks alone would **not** have caught this, because the VM was still running. Turning on ELB health checks in the ASG is what makes application-level failures self-healing.

### Failure 2: Instance termination

- **Simulation:** One app instance was terminated from the EC2 console.
- **Detection:** In-service instances dropped below the desired count of 2.
- **Resolution:** The ASG launched a replacement automatically. It was healthy after _[n]_ minutes, and the site stayed available throughout.

### Failure 3: Connectivity failure from a security group misconfiguration

- **Simulation:** The `app-sg` inbound rule allowing HTTP from `alb-sg` was removed.
- **Detection:** All targets became unhealthy (`Target.Timeout`), and the browser showed **504 Gateway Timeout**.
- **Investigation:** EC2 status checks were 2/2, and `curl localhost/health` over SSH returned `OK`, so the app was running. Because the health checks timed out rather than getting an error code back, the problem was on the network path between the ALB and the instance, which pointed to the security group.
- **Resolution:** The rule was restored, and targets were healthy within about 30 s.
- **Lesson:** A timeout means traffic is being blocked (security group, NACL or routing), while an HTTP error code means the app answered. Telling the two apart narrows down the cause quickly.

## 6. Performance and cost considerations

**Why multiple instances?** One server is a single point of failure: if it crashes, or its AZ has a problem, the site goes down. One server also has a fixed amount of CPU and memory. Two or more servers in different AZs survive the loss of either one.

**How the load balancer improves availability.** It gives users one stable DNS name, spreads requests so no single server is overloaded, and stops sending traffic to failed servers within about 30 seconds. Users never need to know which servers exist.

**How Auto Scaling responds to demand.** CloudWatch measures average CPU every minute. When it stays above the 50% target, the group adds instances. When it stays low, the group removes them, but never below 2. Unhealthy instances are replaced automatically.

**Vertical vs horizontal scaling.** Vertical scaling means moving to a bigger instance (for example `t3.micro` → `t3.large`). It's simple, but it needs downtime to resize, has a hard upper limit, and still leaves a single point of failure. Horizontal scaling means adding more instances of the same size. It needs a load balancer and identical, stateless servers, but it happens without downtime, has practically no ceiling, and improves availability at the same time. This project scales horizontally.

**Instance type, performance and cost.** `t3.micro` costs about **$0.0104/hour** in us-east-1. It's burstable: it earns CPU credits while idle and spends them under load. That fits a lightweight site, but if load stays high for a long time, the instance either throttles or (in "unlimited" mode, the default for t3) incurs extra charges. A compute-optimised type such as `c7g.large` would give steady performance at several times the price. The right choice is the smallest instance that meets the target response time, scaled out horizontally.

**Running cost of this design (us-east-1 on-demand, approximate):**

| Item | Approx. hourly cost |
|---|---|
| 2 × t3.micro app + 1 × t3.micro bastion | $0.031 |
| NAT gateway (+ data processing $0.045/GB) | $0.045 |
| Application Load Balancer (+ LCU usage) | $0.023 + ~$0.008 |
| Public IPv4 addresses (NAT EIP, bastion, ALB) | ~$0.020 |
| **Total** | **≈ $0.13/hour (≈ $3/day, ≈ $90/month)** |

The NAT gateway is the single largest cost item, which surprises many people. Free tier or credits may cover part of this, depending on the account.

**How unnecessary resources increase spend.** The NAT gateway, ALB and Elastic IPs charge every hour they exist, whether or not there's any traffic. A forgotten test environment costs about $90/month. Instances with a maximum capacity set too high, or a scaling policy that never scales in, also waste money.

**Minimising cost without weakening availability:**

- Keep min = 2 (the availability floor) but cap max at 4.
- Use one NAT gateway instead of one per AZ. This is a deliberate trade-off: if AZ A fails, private instances lose **outbound** access, but they still **serve** users through the ALB. That's acceptable here because outbound access is only needed at boot. In production, use one NAT per AZ.
- Use target tracking, so the group scales in automatically after peaks.
- Use small burstable instances, with 1-minute monitoring so the group reacts quickly instead of over-provisioning.
- Stop or terminate the bastion when it isn't needed, or replace it with SSM Session Manager.
- Set a billing budget alert, and **delete the stack after testing**. CloudFormation makes this a single action.
- In production: Savings Plans or Reserved Instances for the base 2 instances, Spot Instances for the burst capacity, and VPC gateway endpoints (free) for S3 traffic to reduce NAT data charges.

## 7. Challenges and solutions

_[Replace or extend these with what actually happened during your deployment.]_

| Challenge | Solution |
|---|---|
| Private instances couldn't install packages during boot, so targets stayed unhealthy | Confirmed the private route table had `0.0.0.0/0 → NAT gateway`, and the NAT gateway was in a **public** subnet |
| The browser kept showing the same instance ID | Browser caching. Added a `Cache-Control: no-store` header and used `curl` in a loop to show distribution |
| Reaching private instances over SSH without copying the private key to the bastion | Used `ssh-agent` with `ssh -J` (ProxyJump) |
| Scale-in seemed "not to work" | Target tracking waits about 15 minutes of low CPU before scaling in, by design. Waited and recorded the timing. |
| _[your own]_ | _[your own]_ |

## 8. Lessons learned

- High availability comes from the **combination** of services. The ALB routes around failures, Auto Scaling replaces failed instances, and multiple AZs protect against a data-centre-level failure. Any one of these alone isn't enough.
- Servers behind a load balancer must be **identical and stateless**. User data plus a launch template guarantees that.
- ELB health checks in the ASG are essential to catch application failures, not just VM failures.
- Security groups that reference other security groups give tight, self-maintaining rules.
- "Private subnet" is a routing decision, not a checkbox.
- Some of the costliest resources (NAT gateway, ALB) are the ones with no visible servers. Tearing down promptly, or using IaC, matters.
- _[your own]_

## 9. Conclusion

The project delivered a web application on AWS that serves customers from multiple servers in two Availability Zones behind an Application Load Balancer. It scales automatically between 2 and 4 instances based on CPU demand, replaces failed servers without manual work, and exposes only the load balancer to the internet. Testing confirmed _[traffic distribution, automatic scale-out and scale-in, and continued availability during instance failures]_. This meets the company's goals of handling growth, staying available and keeping costs under control.

## Appendix A: Screenshot index

See `docs/screenshots/`. Numbers match those in `docs/TESTING.md` and `infrastructure/RUNBOOK.md`.

## Appendix B: Resource names

`nimbus-ha-vpc`, `nimbus-ha-alb`, `nimbus-ha-tg`, `nimbus-ha-lt`, `nimbus-ha-asg`, `nimbus-ha-alb-sg`, `nimbus-ha-bastion-sg`, `nimbus-ha-app-sg`, `nimbus-ha-app-role`, `nimbus-ha-bastion`, `nimbus-ha-dashboard`.
