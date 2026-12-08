# ECS Fargate Platform

A containerised Go API running on **Amazon ECS Fargate** behind an **Application Load Balancer**. All the infrastructure is in **Terraform**, and **GitHub Actions** deploys it over **OIDC**, so there are no AWS access keys anywhere. Deployments are rolling, roll back automatically when they fail, and the service scales on CPU.

I built it in three passes, on purpose: **by hand with the AWS CLI first**, to understand each piece, **then in Terraform**, **then automated with CI/CD**. The [`manual/`](manual/) folder keeps the hand-built version alongside the Terraform.

---

## Architecture

```mermaid
flowchart LR
    dev[git push to main] --> gha[GitHub Actions]
    gha -- "OIDC token<br/>(no stored keys)" --> sts[AWS STS]
    sts -- "temporary credentials" --> gha
    gha -- "docker push<br/>tag = sha-run" --> ecr[(ECR<br/>immutable tags)]
    gha -- "register task def<br/>+ update service" --> svc

    user[Internet] --> alb[ALB :80]
    alb -- "/health checks" --> tg[Target group<br/>type: ip]
    tg --> t1[Fargate task<br/>AZ a]
    tg --> t2[Fargate task<br/>AZ b]

    subgraph svc[ECS service: 2–6 tasks]
        t1
        t2
    end

    ecr -. image pull .-> svc
    svc -- logs --> cw[CloudWatch Logs]
    alb -- "5xx / healthy hosts" --> alarms[CloudWatch alarms] --> sns[SNS email]
    svc -- "avg CPU" --> asg[Target tracking<br/>autoscaling]
```

| Layer | What's in it |
|---|---|
| **Network** | Its own VPC (`10.20.0.0/16`), two public subnets in two AZs, internet gateway. Security groups chained so tasks **only accept traffic from the ALB's security group** |
| **Ingress** | ALB → target group (`ip` type for awsvpc) with `/health` checks every 10s and a 10s deregistration delay |
| **Compute** | ECS Fargate service, 0.25 vCPU / 512 MB tasks, rolling deploys (100% min / 200% max) with the **deployment circuit breaker and automatic rollback** |
| **Scaling** | Target tracking on average service CPU (50%), 2–6 tasks |
| **Observability** | Structured JSON logs to CloudWatch; alarms on target 5xx count and zero healthy hosts, with SNS email |
| **Identity** | Separate execution role (ECS pulls the image, writes logs) and task role (the app's own permissions: deliberately empty) |
| **CI/CD** | GitHub Actions with OIDC; a least-privilege deploy role trusted **only for this repo's `main` branch, pinned by immutable owner and repo IDs** |

---

## What it demonstrates

- **Container platform fundamentals:** ECR → task definition revisions → services → ALB, using awsvpc networking
- **Safe delivery:** rolling deploys, automatic rollback, and a pipeline that **goes red when ECS rolls back** instead of reporting success
- **Keyless CI/CD:** GitHub OIDC → STS temporary credentials, with a deploy role scoped to one ECR repo, one ECS service, and `iam:PassRole` for exactly two roles
- **Clear ownership between Terraform and CI:** Terraform owns the infrastructure; CI owns which version is running (`ignore_changes = [task_definition, desired_count]`)
- **Container hardening:** multi-stage build, distroless non-root image with no shell, read-only root filesystem, graceful SIGTERM shutdown
- **Checks in CI:** `go vet`, Docker build, `terraform fmt`/`validate`, and a Checkov scan on every push and PR

---

## Repository layout

```
.
├── app/                  # Go API + multi-stage Dockerfile (distroless, non-root)
├── manual/               # Pass 1: the stack built by hand with the AWS CLI, plus an ordered teardown script
├── tf/                   # Pass 2: the same stack (and more) in Terraform
│   ├── network.tf        # VPC, subnets, routing, security groups
│   ├── alb.tf            # ALB, target group, listener
│   ├── ecs.tf            # cluster, task definition, service (circuit breaker, lifecycle split)
│   ├── autoscaling.tf    # CPU target tracking
│   ├── monitoring.tf     # SNS + CloudWatch alarms
│   ├── iam.tf            # execution and task roles
│   ├── github_oidc.tf    # OIDC provider + least-privilege deploy role
│   └── ...
└── .github/workflows/
    ├── ci.yml            # vet, build, terraform validate, Checkov
    └── deploy.yml        # Pass 3: build → push → register → deploy → wait for stability
```

### App endpoints

| Endpoint | Purpose |
|---|---|
| `GET /` | Returns the version (`<commit-sha>-<run>`) and the task's hostname, so you can see rolling deploys and load balancing happen |
| `GET /health` | ALB health check. A build made with `BROKEN=true` returns 500 here on purpose |
| `GET /work?n=…` | CPU-heavy endpoint for load testing autoscaling |

---

## Proving it works: a broken deploy, rolled back automatically

I triggered a deliberately broken release (`/health` returns 500) through the pipeline:

```bash
gh workflow run deploy -f broken=true
```

What happened, using real timestamps from the run:

| Time | Event |
|---|---|
| 12:48:48 | Pipeline registers revision `:10` and starts the deploy. Revision `:9` keeps serving all traffic |
| ~12:50 | New tasks start, then fail ALB health checks: `Health checks failed with these codes: [500]` |
| ~12:52 | After 3 failed tasks the circuit breaker trips: `deployment failed: tasks failed to start` → `rolling back to deployment …` |
| ~12:54 | Rollback completes on `:9`: `has reached a steady state` |
| 12:54:39 | Pipeline fails: `Deployment … not found after stabilization. The deployment was likely rolled back by the deployment circuit breaker.` |

**Users only ever got the previous version.** A curl loop against the ALB never returned anything but the old version string. Recovery took about 4 minutes with nobody involved, and the pipeline reported the failure correctly.

<!-- Screenshots: add to docs/ and uncomment
![Deployments table during rollback](docs/rollback-table.png)
![Red pipeline run](docs/pipeline-red.png)
-->

---

## What broke while building it, and how I fixed it

These came up for real during the build. Each one taught me something about how AWS behaves.

**1. GitHub OIDC was rejected even though the trust policy looked right.**
The deploy failed with `Not authorized to perform sts:AssumeRoleWithWebIdentity`. The trust policy in AWS matched my Terraform, and `terraform plan` showed no drift. I looked up the failed `AssumeRoleWithWebIdentity` events in **CloudTrail**, and they showed the actual `sub` claim GitHub sent:
```
expected: repo:eoin-ob/ecs-fargate-platform:ref:refs/heads/main
actual:   repo:eoin-ob@94579194/ecs-fargate-platform@1488406215:ref:refs/heads/main
```
The repo uses GitHub's **immutable subject** format, which adds the numeric owner and repo IDs. Rather than turning that off, I **updated the trust policy to pin the IDs**. That's more secure: it protects against *repo-jacking*, where someone registers a deleted or renamed owner name and recreates the repo to assume the role.

**2. "Apply complete" didn't mean "deploy succeeded".**
Terraform reported `Modifications complete after 1s` on the ECS service. It only asks ECS to start a deploy and never waits for the result. A bad image tag would still produce a green `apply`. So I moved deploys into CI, using `wait-for-service-stability`, which waits for the service to become healthy and **fails if the circuit breaker rolls back**.

**3. Terraform and autoscaling/CI disagreed.**
After scaling the service by hand, `terraform plan` wanted to set `desired_count` back to 2. Once autoscaling and CI change those values at runtime, every `apply` would undo them. I fixed it with `lifecycle { ignore_changes = [desired_count, task_definition] }`: Terraform sets the initial values, then hands ownership over.

**4. Terraform security groups have no outbound rules by default.**
Security groups created in the console get an allow-all outbound rule automatically. Terraform removes it. Without explicit outbound rules, the ALB can't health-check tasks and tasks can't pull from ECR. I added narrowly scoped rules: ALB → tasks on 8080, and tasks → 443.

**5. Telling a platform failure from an app failure.**
With the execution role's policy detached, tasks never reached `RUNNING`:
`ResourceInitializationError: … not authorized to perform: ecr:GetAuthorizationToken … because no identity-based policy allows …`.
That's a **platform/IAM** failure: the container never started, and it's an *implicit* deny. The broken build was the opposite: tasks reached `RUNNING`, then **the app** failed its health checks. Which of the two you're looking at decides where you start debugging.

**6. AWS is eventually consistent, so teardown order matters.**
Deleting things by hand in reverse dependency order still hit `ResourceInUse` on the target group, because ELB hadn't yet registered that the just-deleted ALB's listener was gone. Security groups also couldn't be deleted until the Fargate tasks' network interfaces were released. [`manual/teardown.sh`](manual/teardown.sh) retries for these. Terraform's dependency graph and built-in retries handle the same problem automatically.

**Smaller things I picked up along the way**
- ECS **never reuses task definition revision numbers**, even after you delete revisions.
- ECR **immutable tags** mean a pipeline *rerun* can't push the same tag twice. Adding `GITHUB_RUN_ATTEMPT` to the tag fixes that.
- `iam:PassRole` is scoped to the two task roles, with an `iam:PassedToService` condition. Without that, a pipeline able to register task definitions could hand *any* role in the account to a container.
- `ecr:GetAuthorizationToken`, `ecs:RegisterTaskDefinition` and `ecs:DescribeTaskDefinition` don't support resource-level permissions, so those statements have to use `"*"`, kept apart from the tightly scoped ones.

---

## Running it

### Prerequisites
AWS CLI (signed in), Terraform ≥ 1.6, Docker, the GitHub CLI (`gh`), and [`hey`](https://github.com/rakyll/hey) for load testing.

### 1. Bootstrap
The ECS service needs an image to exist before it can start, so create the registry first:

```bash
cd tf
terraform init
terraform apply -target=aws_ecr_repository.app

REGISTRY=$(terraform output -raw ecr_repository_url | cut -d/ -f1)
aws ecr get-login-password | docker login --username AWS --password-stdin $REGISTRY
docker build --platform linux/amd64 --build-arg VERSION=v1 -t $(terraform output -raw ecr_repository_url):v1 ../app
docker push $(terraform output -raw ecr_repository_url):v1

terraform apply          # everything else
curl $(terraform output -raw app_url)
```

Set `github_oidc_subject_prefix` in `variables.tf` to match your repo:
```bash
gh api repos/OWNER/REPO/actions/oidc/customization/sub --jq .sub_claim_prefix
```

### 2. Connect GitHub
Add these as **repository variables** (not secrets, because nothing here is a credential):

| Variable | Value |
|---|---|
| `AWS_REGION` | `eu-west-1` |
| `AWS_ROLE_ARN` | `terraform output -raw github_role_arn` |
| `ECR_REPOSITORY` | `ecs-demo` |
| `ECS_CLUSTER` | `ecs-demo` |
| `ECS_SERVICE` | `ecs-demo-svc` |
| `TASK_FAMILY` | `ecs-demo` |

From here on, any push to `main` that changes `app/` deploys automatically.

### 3. Try it out
```bash
# watch versions and hosts change during a deploy
URL=$(terraform output -raw app_url)
while true; do curl -s $URL | jq -c '{version,host}'; sleep 2; done

# a broken release, rolled back by the circuit breaker
gh workflow run deploy -f broken=true

# autoscaling under load
hey -z 4m -c 50 "$URL/work?n=300000"
```

### 4. Tear down
```bash
terraform destroy
```

---

## Cost

About **$0.05–0.10 an hour** while it's running: the ALB, two small Fargate tasks, and public IPv4 addresses. There's no NAT gateway. Destroy it between sessions; rebuilding takes about 5 minutes.

---

## Deliberate trade-offs, and what production would change

| Demo choice | Why | Production |
|---|---|---|
| Tasks in public subnets with public IPs | Avoids a NAT gateway (~$33/month each) | Private subnets plus NAT, or VPC endpoints for ECR, S3 and Logs |
| HTTP listener only | No domain or certificate needed | ACM certificate, HTTPS listener, HTTP→HTTPS redirect, AWS WAF |
| Local Terraform state | Fastest to start | S3 backend with native locking; Terraform plan/apply run in CI with approvals |
| One environment | Scope | Separate dev and prod accounts, GitHub Environments with required reviewers (and a matching OIDC `sub`) |
| Rolling deploy | Simple, and shows the circuit breaker | Blue/green for instant cut-back; canary analysis on real metrics |
| Container Insights off | Billed per metric | On, plus distributed tracing (ADOT / X-Ray) |
| Checkov set to `soft_fail` | Several findings are the deliberate trade-offs above | Fail the build, with documented suppressions for accepted risks |

---

## What I'd do next
- Move tasks to private subnets with VPC endpoints, and record the NAT vs endpoints decision
- Add HTTPS with ACM and a custom domain
- Remote state in S3, and a Terraform plan-on-PR / apply-on-merge pipeline
- Extract the ECS service into a reusable module once there's a second service to deploy