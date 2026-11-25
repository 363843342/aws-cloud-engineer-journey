| Service | Total / Daily (Nov-17) | Most Likely Cost Drivers | Related Lab |
| :--- | :--- | :--- | :--- |
| **VPC** | $3.80 / $0.24 | **Public IPv4 address charges** (AWS bills `$0.005/hour` per public IPv4 address, or `$0.12/day` each; `$0.24/day` matches **2 public IPs**, such as an ECS task's assigned public IP or lingering Elastic IPs) | Week 5 / 8 / 9 |
| **Relational Database Service** | $0.60 / $0.03 | At `$0.03/day`, the DB instance is likely stopped or deleted; charges usually come from **unremoved RDS snapshots**, automated backup storage, or minor storage/network usage exceeding Free Tier limits | Week 4 |
| **EC2-Other** | $0.34 / $0.10 | Primarily **NAT Gateway** usage (not included in Free Tier, `$0.045/hour`), **lingering EBS volumes or snapshots**, and cross-AZ data transfer fees | Week 3 / 5 / 6 / 8 |
| **Elastic Container Service** | $0.01 / $0.01 | **ECS Fargate** task runtime (Fargate is not included in Free Tier and is billed per second; 0.25 vCPU + 0.5 GB memory running for ~1 hour costs around `$0.01`) | Week 9 / 10 |


# Week 11 — AWS Well-Architected Framework Review: PropertyLite

## System Under Review
PropertyLite is a containerized Flask API serving real estate listing data. As of Week 11, the workload runs as a single ECS Fargate task (`property-api-service` in `training-cluster`) inside a Terraform-managed two-AZ VPC, deployed via GitHub Actions with OIDC authentication and monitored with a CloudWatch dashboard and CPU utilization alarm.

In Week 12 (Capstone), this environment will be consolidated into a fully Terraform-managed production architecture behind an Application Load Balancer (ALB), backed by a real data store (RDS/DynamoDB), and hardened with **Blue/Green deployments** and a **tested AZ-failure Disaster Recovery (DR) runbook**.

---

## Scoring Rubric (1–5)
* **1 / 5** — Not addressed or high production risk.
* **2 / 5** — Basic prototype/single-point-of-failure setup; significant work needed for production.
* **3 / 5** — Core cloud patterns and automation in place, but missing production hardening or validation.
* **4 / 5** — Production-ready with minor optimization opportunities remaining.
* **5 / 5** — Fully hardened, automated, and validated through live operational drills.

---

## Six-Pillar Summary

| Pillar | Score | Primary Gap | Planned Fix (Week 12) |
| :--- | :---: | :--- | :--- |
| **Operational Excellence** | 3 / 5 | In-place ECS updates lack pre-cutover validation and fast rollback; monitoring is managed via CLI instead of Terraform. | Implement Blue/Green deployments with a second target group and ECS service revision, and manage CloudWatch/SNS in Terraform. |
| **Security** | 3 / 5 | ECS tasks run in public subnets with public IPs assigned, and the CI/CD role uses overly broad `AmazonECS_FullAccess`. | Move ECS tasks into private subnets behind an internet-facing ALB and scope the CI/CD IAM policy to specific cluster/service ARNs. |
| **Reliability** | 2 / 5 | Single ECS task (`desired_count = 1`) creates a single point of failure with no verified AZ-failover behavior. | Scale to at least 2 tasks across 2 AZs behind an ALB and execute a live AZ-failure DR drill to measure real RTO and RPO. |
| **Performance Efficiency** | 2 / 5 | Application still reads from a local static CSV file and lacks load-based auto scaling. | Refactor `load_properties()` to query RDS/DynamoDB and configure ECS Target Tracking auto scaling on CPU utilization. |
| **Cost Optimization** | 3 / 5 | ECR accumulates untagged/old images indefinitely, and hourly resources (NAT Gateway, ALB) incur cost when idle. | Add an ECR lifecycle policy to prune old images and tear down non-active environments via `terraform destroy`. |
| **Sustainability** | 3 / 5 | CloudWatch Logs retain data indefinitely, and tasks run 24/7 on x86 Fargate without right-sized retention or scheduling. | Configure a 7–14 day CloudWatch log retention policy and evaluate migrating container builds to ARM64 (AWS Graviton) Fargate. |

---

## Detailed Pillar Assessment

### 1. Operational Excellence — 3 / 5
* **Current State:** Infrastructure is provisioned via Terraform, deployments are automated through GitHub Actions using OIDC, and CloudWatch dashboards/alarms monitor ECS CPU utilization.
* **Gap:** Deployments currently rely on `aws ecs update-service --force-new-deployment`, which performs an in-place update without isolated pre-cutover health validation or an instant rollback path. Additionally, the Week 11 CloudWatch dashboard and SNS alarm were created via CLI rather than Terraform.
* **Fix:** Implement a Blue/Green deployment workflow using a second ALB target group and a second ECS service revision, cutting traffic over only after health checks pass and documenting the rollback procedure. Import or codify all CloudWatch and SNS resources in Terraform.

### 2. Security — 3 / 5
* **Current State:** Root account MFA is enabled, IAM Access Analyzer is active with zero findings, and GitHub Actions authenticates via short-lived OIDC tokens instead of static AWS keys.
* **Gap:** The ECS Fargate task currently runs in public subnets with `assign_public_ip = true`, exposing port 8080 directly to the internet. In addition, the `github-actions-deploy-role` holds the broad `AmazonECS_FullAccess` managed policy.
* **Fix:** Move ECS tasks into private subnets and restrict their security group to accept port 8080 traffic exclusively from the ALB security group. Replace `AmazonECS_FullAccess` with a least-privilege inline policy scoped strictly to `training-cluster` and `property-api-service`.

### 3. Reliability — 2 / 5
* **Current State:** The VPC spans two Availability Zones (`us-east-1a` and `us-east-1b`) and uses managed ECS Fargate to eliminate host-level patching.
* **Gap:** The service runs with `desired_count = 1`, meaning an AZ outage or task crash causes immediate downtime. Failover recovery behavior has never been tested under fault conditions.
* **Fix:** Increase `desired_count` to at least 2 distributed across both private subnets behind a multi-AZ ALB. Conduct a live Disaster Recovery drill simulating an AZ outage (stopping tasks in one AZ or blocking a subnet route) and document the measured RTO and RPO in a one-page DR runbook.

### 4. Performance Efficiency — 2 / 5
* **Current State:** PropertyLite runs in a lightweight `python:3.12-slim` container on Fargate (`256` CPU / `512` MiB memory).
* **Gap:** The application still reads `rets_property_sample.csv` from local container storage, which does not scale for real concurrent queries or live data updates, and the ECS service has no auto-scaling policy configured.
* **Fix:** Update `load_properties()` to query the sanitized RDS/DynamoDB `Properties` table instead of the CSV file, and attach a Target Tracking scaling policy to the ECS service (e.g., scaling out when average CPU exceeds 70%).

### 5. Cost Optimization — 3 / 5
* **Current State:** A Zero-Spend AWS Budget alert is active, the VPC uses a single NAT Gateway to minimize hourly spend, Fargate uses minimal CPU/memory allocations, and Cost Explorer is reviewed weekly.
* **Gap:** Every CI/CD push adds a new container image to ECR with no expiration rules, causing storage costs to grow over time, and always-on hourly resources (NAT Gateway, ALB) accrue charges during inactive periods.
* **Fix:** Apply an ECR lifecycle policy to retain only the most recent 5–10 images, add a free VPC Gateway Endpoint if using DynamoDB/S3 to avoid NAT data-processing fees, and use `terraform destroy` when the training environment is not actively in use.

### 6. Sustainability — 3 / 5
* **Current State:** Serverless Fargate compute avoids idle over-provisioned EC2 instances by sharing underlying AWS host capacity and running compact container allocations.
* **Gap:** CloudWatch log groups default to never expiring, accumulating unnecessary storage indefinitely, and workloads run continuously on standard x86 compute.
* **Fix:** Set explicit 7-day or 14-day retention policies on all CloudWatch log groups in Terraform, and plan a migration to multi-arch/ARM64 container images running on AWS Graviton Fargate for better performance per watt.

---

## Week 12 Remediation Priority Checklist
- [ ] Consolidate VPC, ALB, private-subnet ECS Fargate, data store, and CloudWatch/SNS into one Terraform stack.
- [ ] Refactor `propertylite/app.py` (`load_properties()`) to read from RDS/DynamoDB instead of CSV.
- [ ] Configure Blue/Green deployment (second target group + second ECS revision + rollback procedure).
- [ ] Execute AZ-failure Disaster Recovery drill and record actual RTO and RPO.
- [ ] Tighten IAM permissions on `github-actions-deploy-role` and add ECR/CloudWatch lifecycle policies.
