# Week 12 — Capstone: PropertyLite in Production

This directory contains the final, production-ready deployment of **PropertyLite**, consolidating all infrastructure, security, CI/CD, and observability practices from Weeks 1–11 into a single, fully automated **Terraform** configuration.

## 🎥 Walkthrough Video

Watch the 10-minute end-to-end architecture walkthrough, live Blue/Green deployment, and Disaster Recovery (DR) simulation:
👉 **[YouTube Walkthrough Video](https://youtu.be/aWgeTubSV8I)**

---

## 🏗️ Final Architecture

![PropertyLite Final Architecture](./diagram.jpg)

### Consolidated Components (100% Terraform-Managed)
* **Networking (Week 5 & 8):** Custom VPC (`10.1.0.0/16`) in `us-west-1` spanning two Availability Zones (`us-west-1a`, `us-west-1c`), with 2 public subnets, 2 private subnets, and one NAT Gateway per AZ for high availability.
* **Compute & Load Balancing (Week 6 & 9):** Containerized PropertyLite running on **ECS Fargate** inside private subnets (no public IPs), fronted by an **Application Load Balancer (ALB)** with security-group-to-security-group least-privilege rules.
* **Data Layer (Week 4):** Refactored `propertylite/app.py` to query **Amazon DynamoDB** (`Properties` table, `PAY_PER_REQUEST`, multi-AZ replicated) instead of a local CSV file. ECS tasks assume a dedicated IAM Task Role scoped strictly to `dynamodb:GetItem`, `Scan`, and `Query` on the `Properties` table.
* **CI/CD (Week 10):** Automated **GitHub Actions** pipeline authenticating to AWS via **OIDC** (no long-lived access keys) to build, push to ECR, and trigger ECS deployments on pushes to `main`.
* **Observability (Week 11):** ECS Container Insights enabled, with a Terraform-managed **CloudWatch Dashboard**, **SNS Topic**, and **High CPU Utilization Alarm** (>70% over 2 evaluation periods).

---

## 📊 Observability (CloudWatch Dashboard & Alarm)

![CloudWatch CPU Utilization](../week-06/CPUUtilization.PNG)

---

## 🚀 Setup & Teardown Instructions

### Prerequisites
* AWS CLI v2 configured for `us-west-1`
* Terraform >= 1.5
* Docker (for building and pushing images to ECR)

### 1. Build & Push Initial Container Image
```bash
cd propertylite
aws ecr get-login-password --region us-west-1 | \
  docker login --username AWS --password-stdin <account-id>.dkr.ecr.us-west-1.amazonaws.com

docker build -t property-api:v1-blue .
docker tag property-api:v1-blue <account-id>.dkr.ecr.us-west-1.amazonaws.com/property-api:v1-blue
docker push <account-id>.dkr.ecr.us-west-1.amazonaws.com/property-api:v1-blue
```

### 2. Deploy Infrastructure from Scratch
```bash
cd week-12
terraform init
terraform plan -var="alert_email=<your-email>"
terraform apply -var="alert_email=<your-email>"
```
> **Note:** Confirm the AWS SNS subscription email sent to your inbox so CloudWatch Alarms can deliver notifications.

### 3. Seed Sample Data into DynamoDB
```bash
aws dynamodb put-item --region us-west-1 --table-name Properties \
  --item '{"L_ListingID":{"S":"R100234"},"L_City":{"S":"Sacramento"},"L_Keyword2":{"N":"3"},"L_SystemPrice":{"N":"450000"},"L_Status":{"S":"Active"}}'
```

### 4. Verify Endpoints
```bash
ALB_DNS=$(terraform output -raw alb_dns)
curl http://$ALB_DNS/health
curl http://$ALB_DNS/properties/R100234
```

### 5. Teardown (Cleanup)
To avoid ongoing NAT Gateway and ALB charges, destroy all resources with a single command:
```bash
cd week-12
terraform destroy -var="alert_email=<your-email>"
```

---

## 🛡️ Production-Readiness Depth Items

### Depth Item 1: Blue/Green Deployment & Rollback

#### Architecture
* Two ALB Target Groups (`property-tg-blue`, `property-tg-green`) with `/health` checks every 15 seconds.
* Two ECS Fargate Services (`property-api-blue`, `property-api-green`).
* Two ALB Listeners: **Port 80 (Production)** controlled by the Terraform variable `active_color`, and **Port 8080 (Preview)** always pointing to the inactive environment.

#### Cutover Sequence
1. **Deploy Green:** Push `v2-green` image to ECR and scale up `property-api-green` (`green_desired_count=2`) while `active_color` remains `"blue"`.
2. **Pre-Cutover Verification:** Confirm `property-tg-green` targets are `healthy` and validate the preview endpoint (`curl http://$ALB_DNS:8080/health` returns `v2-green`).
3. **Traffic Cutover:** Run `terraform apply -var="active_color=green"`. ALB switches Port 80 traffic to Green with zero downtime (verified via continuous `curl` polling).
4. **Scale Down Blue:** After verifying stability, set `blue_desired_count=0`.

#### Rollback Procedure
If an issue is detected after cutover (while Blue tasks are still warm), immediately revert traffic back to Blue:
```bash
terraform apply \
  -var="alert_email=<your-email>" \
  -var="active_color=blue" \
  -var="green_image_tag=v2-green" \
  -var="green_desired_count=2"
```
* **Observed Cutover / Rollback Time:** `<e.g., ~5–10 seconds>` with zero `5xx` errors.

---

### Depth Item 2: Disaster Recovery (DR) Runbook — Single-AZ Failure

#### Simulation Method
1. Verified 2 running ECS tasks distributed across `us-west-1a` and `us-west-1c`.
2. Started a 1-second interval `curl` availability monitor against `http://$ALB_DNS/health`.
3. Injected a full AZ network outage by associating a **Deny-All Network ACL (Blackhole NACL)** to the `us-west-1a` private subnet at timestamp `T0`.
4. Observed ALB health checks deregistering the unreachable task and ECS automatically launching a replacement task in the surviving AZ (`us-west-1c`) until `2/2` tasks were healthy at timestamp `T1`.
5. Restored the original NACL association and deleted the temporary Blackhole NACL.

#### Measured Recovery Metrics
| Metric | Measured Result | Notes |
| :--- | :--- | :--- |
| **Service Availability RTO** | `<e.g., ~30 seconds>` | Time until ALB stopped routing to `us-west-1a` and all requests returned `HTTP 200` via `us-west-1c`. |
| **Full Capacity RTO (`T1 - T0`)** | `<e.g., ~90–120 seconds>` | Time until ECS provisioned and passed health checks for a replacement task in `us-west-1c`. |
| **RPO (Data Loss Window)** | **0 seconds** | DynamoDB synchronously replicates across multiple AZs; reads/writes remained intact throughout the outage. |

---

## ✅ Final Deliverable Checklist
- [x] Architecture diagram of the final, consolidated state (`diagram.jpg`)
- [x] Terraform code that deploys the whole environment from scratch
- [x] README with setup/teardown instructions
- [x] CloudWatch dashboard + alarm screenshot
- [x] Write-up of Blue/Green Deployment & Disaster Recovery Runbook
- [x] Recorded walkthrough video linked in README
- [ ] Practice exam scores logged with weak-domain notes