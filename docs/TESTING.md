# Testing and evidence checklist

Work through these tests in order after the deployment in [`infrastructure/RUNBOOK.md`](../infrastructure/RUNBOOK.md) is healthy. Each test lists what to do, what you should see, and the screenshot to save in `docs/screenshots/`.

**Fill in the "Observed" lines as you go**, with times and what actually happened. The report's results and scaling sections are built from them, so real numbers matter more than perfect ones.

Throughout, the load balancer address is `nimbus-ha-alb-2013925881.us-east-1.elb.amazonaws.com`. If you rebuild the stack, replace it with the new DNS name from EC2 → Load Balancers. Run these commands on **your own computer**, not on an instance.

Two commands are used a lot. The first sends 20 requests and counts which instance answered each one.

macOS / Linux / Git Bash:
```bash
for i in $(seq 1 20); do curl -s http://nimbus-ha-alb-2013925881.us-east-1.elb.amazonaws.com/health; done | sort | uniq -c
```
Windows PowerShell:
```powershell
1..20 | % { (Invoke-WebRequest -UseBasicParsing http://nimbus-ha-alb-2013925881.us-east-1.elb.amazonaws.com/health).Content.Trim() } | Group-Object | Select Count,Name
```

---

## 1. Application testing

| # | Test | Expected | Screenshot |
|---|---|---|---|
| 1.1 | Open `http://nimbus-ha-alb-2013925881.us-east-1.elb.amazonaws.com` | Homepage loads with the blue "Served by" bar | `14-app-instance-a.png` |
| 1.2 | Click Home, About, Services, Contact | Each link scrolls to its section | `16-app-navigation.png` (Services or Contact section) |
| 1.3 | Shrink the browser to phone width, or use DevTools device mode | Menu turns into ☰ and the layout stacks | `17-app-mobile.png` |
| 1.4 | Refresh several times | Instance ID and AZ change between two values | `15-app-instance-b.png` (a different instance from 1.1) |

Observed: ______

## 2. Load balancer testing

| # | Test | Expected | Screenshot |
|---|---|---|---|
| 2.1 | EC2 → Load balancers → `nimbus-ha-alb` → Listeners | HTTP:80 forwarding to `nimbus-ha-tg` | `08-alb-listener.png` |
| 2.2 | Target groups → `nimbus-ha-tg` → Targets | 2 targets **healthy**, in 2 AZs | `13-targets-healthy.png` |
| 2.3 | Run the 20-request command | Roughly 10/10 split between two instance IDs | `18-traffic-distribution.png` (terminal) |
| 2.4 | Unhealthy target detection | Covered in failure 1 (section 5) | |

Observed split: ______

## 3. Auto Scaling testing

### 3.1 Scale-out

1. Open the CloudWatch dashboard and the ASG's **Activity** tab in two browser tabs.
2. SSH to **each** app instance through the bastion (see RUNBOOK, "SSH access") and start a CPU load that runs for 10 minutes:
   ```bash
   stress-ng --cpu 0 --timeout 600s &
   ```
   `--cpu 0` uses every vCPU. Do this on **both** instances, so the group average goes well above 50%.
3. Within about 3 to 5 minutes, the target tracking alarm (`TargetTracking-nimbus-ha-asg-AlarmHigh-...`) goes into **In alarm**, and the ASG raises desired capacity, up to 4.
4. Record the time stress started, the time the alarm fired, and the time the new instances became healthy.

📸 `19-cpu-high-alarm.png` (CloudWatch → Alarms showing AlarmHigh in alarm)
📸 `20-scale-out-activity.png` (ASG → Activity showing "Launching a new EC2 instance")
📸 `21-scale-out-instances.png` (ASG → Instance management showing 3 or 4 instances)
📸 `22-scale-out-targets.png` (target group showing the new targets healthy)

Observed: stress started __:__, alarm __:__, desired went from 2 to __ at __:__, new targets healthy at __:__

### 3.2 Scale-in

1. Let `stress-ng` finish (10 minutes), or stop it with `pkill stress-ng` on each instance.
2. Wait. Scale-in is deliberately slower than scale-out: the AlarmLow alarm needs about **15 minutes** of low CPU before it fires. This protects against removing capacity too early.
3. The ASG terminates the extra instances, but never goes below the minimum of 2.

📸 `23-cpu-low-alarm.png` (AlarmLow in alarm)
📸 `24-scale-in-activity.png` (Activity showing "Terminating EC2 instance")
📸 `25-dashboard-scaling.png` (dashboard showing CPU rising and falling and the instance count going 2 → 4 → 2; take this at the end)

Observed: load stopped __:__, scale-in started __:__, back to 2 instances __:__

### 3.3 Unhealthy instance replacement

Covered in failures 1 and 2 (section 5).

## 4. Availability testing

| # | Test | Expected | Screenshot |
|---|---|---|---|
| 4.1 | During failure 1, keep refreshing the site | Site stays up and is served only by the healthy instance | `28-app-still-up.png` |
| 4.2 | ASG → Instance management | Instances in two different AZs (e.g. `us-east-1a` and `us-east-1b`) | `11-asg-instances.png` |

## 5. Simulated failures (at least two are required, three are given)

For each failure, record: **what you broke, how you detected it, what the root cause was, how it was resolved, and how long recovery took.**

### Failure 1: Web server crashes on one instance

1. SSH to one app instance and stop the web server:
   ```bash
   sudo systemctl stop httpd
   ```
2. **Detect:** within about 30 seconds (2 failed checks × 15 s), the target group marks it **unhealthy**, with reason `Target.FailedHealthChecks` or `Target.Timeout`. 📸 `26-target-unhealthy.png`
3. **Impact:** run the 20-request command. Every response now comes from the healthy instance, and the site stays up. 📸 `27-traffic-one-instance.png`, `28-app-still-up.png`
4. **Recovery:** because the ASG uses ELB health checks, it terminates the unhealthy instance and launches a replacement automatically. 📸 `29-asg-replace-unhealthy.png` (Activity: "an instance was taken out of service in response to an ELB system health check failure")
5. Wait until the new target is healthy.

Observed: stopped __:__, unhealthy __:__, replacement launched __:__, healthy __:__

### Failure 2: An instance is terminated (simulated server or AZ loss)

1. EC2 → Instances → select one `nimbus-ha-app` instance → Instance state → **Terminate**.
2. **Detect:** the target deregisters, and the ASG shows in-service instances below desired.
3. **Recovery:** the ASG launches a replacement to get back to 2. The replacement may go into the same AZ, because the ASG balances across AZs.
📸 `30-instance-terminated.png`, `31-asg-replacement-launch.png`

Observed: terminated __:__, replacement healthy __:__

### Failure 3 (optional, good for "investigating connectivity problems"): security group misconfiguration

1. In `nimbus-ha-app-sg`, delete the inbound **HTTP 80 from `nimbus-ha-alb-sg`** rule.
2. **Detect:** all targets go unhealthy with `Target.Timeout`, and the browser shows **504 Gateway Timeout**. 📸 `32-504-error.png`, `33-all-targets-unhealthy.png`
3. **Investigate:** the instances are running and `curl localhost/health` works over SSH, so the app is fine. The problem is the network path from the ALB to the instance, which points to the security group.
4. **Resolve:** re-add the rule (HTTP 80, source `nimbus-ha-alb-sg`). Targets go healthy again within about 30 seconds.

**Important:** ELB health checks will make the ASG start replacing instances during this test. That's expected. Fix the rule quickly, within about 2 minutes, and let it settle.

Observed: ______

## 6. Security testing

| # | Test | Expected | Screenshot |
|---|---|---|---|
| 6.1 | EC2 → app instance → Networking | **No public IPv4 address**, private subnet only | `34-app-no-public-ip.png` |
| 6.2 | `curl -m 5 http://<BASTION_PUBLIC_IP>` | Times out, because only port 22 is open on the bastion | `35-bastion-http-blocked.png` |
| 6.3 | SSH to the bastion from another network (e.g. phone hotspot) without updating the rule | Times out, because SSH is limited to your IP | `36-ssh-blocked-other-ip.png` |
| 6.4 | SSH to an app instance directly from your laptop (its private IP) | Not reachable, because it's only reachable through the bastion | (note in report) |
| 6.5 | Security group inbound rules | Exactly the rules in the RUNBOOK table, with no `0.0.0.0/0` on port 22 anywhere | `03`, `04`, `05` from deployment |

## 7. Monitoring evidence

| What | Where | Screenshot |
|---|---|---|
| EC2 status checks | EC2 → Instances → Status check column (2/2 checks passed) | `37-ec2-status-checks.png` |
| Target health | Target group → Targets / Monitoring tab | `13`, `26` |
| Auto Scaling activity | ASG → Activity history | `20`, `24`, `29` |
| CPU utilization | CloudWatch dashboard or ASG → Monitoring | `25-dashboard-scaling.png` |

---

When you've finished all the tests, **tear everything down** (see the RUNBOOK) and send me your "Observed" notes. I'll use them to finish the report.
