# Secure Automated Backup and Audit Pipeline on AWS

An end to end cloud project: a private application server that backs itself up to Amazon S3 on a schedule, can never delete those backups, and has every backup recorded automatically by an event driven, serverless audit trail.

Built in Europe (Ireland), `eu-west-1`, as my first semester project in the AltSchool Africa Cloud Engineering programme (Karatu 2026).

---

## Table of Contents

1. [Project Overview](#project-overview)
2. [Architecture and System Design](#architecture-and-system-design)
3. [AWS Services and Responsibilities](#aws-services-and-responsibilities)
4. [Step by Step Implementation Walkthrough](#step-by-step-implementation-walkthrough)
   - [Step 1: VPC, subnets and route tables](#step-1-vpc-subnets-and-route-tables)
   - [Step 2: Security groups and the bastion host](#step-2-security-groups-and-the-bastion-host)
   - [Step 3: The private application server](#step-3-the-private-application-server)
   - [Step 4: A temporary NAT Gateway and the AWS CLI](#step-4-a-temporary-nat-gateway-and-the-aws-cli)
   - [Step 5: The S3 gateway endpoint](#step-5-the-s3-gateway-endpoint)
   - [Step 6: A private S3 bucket](#step-6-a-private-s3-bucket)
   - [Step 7: IAM and write only enforcement](#step-7-iam-and-write-only-enforcement)
   - [Step 8: The data generator service](#step-8-the-data-generator-service)
   - [Step 9: The backup script and cron schedule](#step-9-the-backup-script-and-cron-schedule)
   - [Step 10: The audit table in DynamoDB](#step-10-the-audit-table-in-dynamodb)
   - [Step 11: The Lambda audit function and S3 trigger](#step-11-the-lambda-audit-function-and-s3-trigger)
   - [Step 12: Proving the endpoint replaces the NAT](#step-12-proving-the-endpoint-replaces-the-nat)
   - [Step 13: Budget alert and teardown](#step-13-budget-alert-and-teardown)
5. [Security and Compliance Analysis](#security-and-compliance-analysis)
6. [Verification and Test Results](#verification-and-test-results)
7. [Challenges and Lessons Learned](#challenges-and-lessons-learned)
8. [Cost Considerations](#cost-considerations)
9. [Cleanup and Teardown Guide](#cleanup-and-teardown-guide)
10. [What I Would Improve in Production](#what-i-would-improve-in-production)
11. [Repository Structure](#repository-structure)
12. [Credits, Author and Licence](#credits-author-and-licence)

---

## Project Overview

A company runs a private application server. The server has no public IP address. It has to back itself up automatically, but it must not be able to delete old backups, so that an attacker or a mistake cannot erase them. Every new backup must also be recorded in an audit log with no human involved.

The risk behind this design is a common one. If a backup server holds permission to delete or overwrite its own backups, anyone who compromises the server, for example through ransomware, can use its credentials to destroy the history that was meant to protect the company. This project removes that option.

### Key Objectives

- **No direct internet access to the server.** The app server sits in a private subnet with no public IPv4 address. The only way in is through a bastion host.
- **Write only backups.** The server's IAM role allows `s3:PutObject` on one prefix and nothing else, so it can create backups but cannot delete, read or list them.
- **No stored credentials.** The server gets temporary credentials from an IAM role. No access keys live on it.
- **Automatic backups.** A systemd service produces data, and a cron job archives and uploads it every 10 minutes.
- **A hands off audit trail.** An S3 event triggers a Lambda function that records every backup in DynamoDB.
- **Cost awareness.** A temporary NAT Gateway is replaced by a free S3 gateway endpoint, a budget alert guards the bill, and everything is deleted at the end.

---

## Architecture and System Design

![Architecture diagram](architecture/architecture.png)

**Flow in one breath:** I connect to a bastion host in the public subnet, then hop to the private app server. A systemd service writes a line to a log file every 30 seconds. Every 10 minutes, cron runs `backup.sh`, which archives that folder and uploads it to S3 through the gateway endpoint. The upload fires an S3 event, a Lambda function wakes up, and it writes one record into DynamoDB.

---

## AWS Services and Responsibilities

| Service | Component | Role |
|---|---|---|
| **Amazon VPC** | `backup-vpc` (`10.0.0.0/16`) | Network boundary separating public edge compute from the private workload |
| **Amazon EC2** | `bastion-host` | Single entry point. SSH allowed from my IP only |
| **Amazon EC2** | `private-app-server` | Runs the data generator and the scheduled backups. No public IP |
| **VPC endpoint** | S3 gateway endpoint | Lets the private server reach S3 without a NAT Gateway |
| **Amazon S3** | `server-backup-bucket-2026` | Private bucket with Block Public Access on, holding backups under `backups/` |
| **AWS IAM** | `ec2-backup-role`, Lambda execution role | Least privilege for the server and for the function |
| **AWS Lambda** | `backup-audit-function` | Python function that turns each S3 upload event into an audit record |
| **Amazon DynamoDB** | `backup-log` | On demand table storing one record per backup |
| **Amazon CloudWatch** | Lambda log group | Logs each function invocation |
| **AWS Budgets** | `budget alert` | Cost alarm so a forgotten NAT Gateway cannot surprise me |

---

## Step by Step Implementation Walkthrough

All resources are in Europe (Ireland), `eu-west-1`. The bucket, the endpoint and the Lambda must share one region, so I chose it once and never changed it. Screenshots are in [`screenshots/`](screenshots/), and the exact files are in [`src/`](src/) and [`policies/`](policies/).

### Step 1: VPC, subnets and route tables

I created `backup-vpc` with the range `10.0.0.0/16` and enabled DNS hostnames. Inside it I created two subnets in one availability zone: `public-subnet` (`10.0.1.0/24`, auto assign public IPv4 on) and `private-subnet` (`10.0.2.0/24`, auto assign public IPv4 off). Then I attached an internet gateway, `backup-igw`.

Two route tables decide which subnet is public:

- `public-rt` sends `0.0.0.0/0` to the internet gateway and is associated with the public subnet.
- `private-rt` has no internet route and is associated with the private subnet only.

The "public" and "private" labels are not settings. A subnet is public because its route table points internet traffic at an internet gateway, and for no other reason.

<img width="1919" height="923" alt="resource map" src="https://github.com/user-attachments/assets/7f64cb56-126c-40bc-b5c7-98d7a74084a3" />

*Figure 1: Resource map of `backup-vpc` showing the two subnets, route tables and internet gateway.*

[![Route tables](screenshots/step-01b-route-tables.png)](screenshots/step-01b-route-tables.png)
*Figure 2: `public-rt` with its internet gateway route, and `private-rt` with the S3 endpoint route.*

---

### Step 2: Security groups and the bastion host

Two security groups chain together:

- `bastion-sg` allows SSH (port 22) from **My IP** only.
- `app-sg` allows SSH (port 22) with the **source set to `bastion-sg`**. I chose the group by name and did not type an IP range, so only the bastion can ever reach the app server.

`0.0.0.0/0` is never used on SSH. The bastion (`bastion-host`) is an Ubuntu 24.04 `t3.micro` in the public subnet with a public IP.

<img width="1913" height="879" alt="bastion sg" src="https://github.com/user-attachments/assets/7d0805f9-85ef-4375-93d0-7cc219128f37" /><img width="1915" height="800" alt="app sg" src="https://github.com/user-attachments/assets/38568802-d4bd-4298-9d88-90230115762c" />

*Figure 3: Inbound rules for `bastion-sg` (source is my IP) and `app-sg` (source is the bastion security group).*

---

### Step 3: The private application server

`private-app-server` is an Ubuntu 24.04 `t3.micro` in the private subnet, launched with auto assign public IP **disabled** and `app-sg` attached. Its details show only a `10.0.2.x` address.

I reach it with SSH agent forwarding, so my `.pem` key stays on my laptop and is never copied to the bastion:

```bash
ssh-add backup-key.pem
ssh -A ubuntu@<bastion-public-ip>
ssh ubuntu@<app-server-private-ip>
```

[![App server has no public IP](screenshots/step-03a-app-server-no-public-ip.png)](screenshots/step-03a-app-server-no-public-ip.png)
*Figure 4: The app server with a private IP only and an empty public IPv4 field.*

<img width="522" height="428" alt="ssh hop 1" src="https://github.com/user-attachments/assets/cba986ab-a032-4c5a-8239-2b23a7cb91c0" />

*Figure 5: The SSH hop through the bastion, with the prompt showing the private IP.*

---

### Step 4: A temporary NAT Gateway and the AWS CLI

A server with no internet cannot install software, and I needed the AWS CLI on it. So I created a NAT Gateway, `temp-nat`, in the **public** subnet with a new Elastic IP, and added `0.0.0.0/0` to it in `private-rt`. A NAT Gateway bills by the hour, so I kept this step short.

With the NAT in place I installed the CLI and set only the region:

```bash
sudo apt update
sudo apt install unzip -y
curl "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "awscliv2.zip"
unzip awscliv2.zip
sudo ./aws/install
aws --version
aws configure set region eu-west-1
```

No access key is ever entered. I confirmed `aws --version` printed a version before moving on, because once the NAT is gone nothing more can be downloaded.

[![NAT Gateway and CLI install](screenshots/step-04-nat-gateway-and-cli.png)](screenshots/step-04-nat-gateway-and-cli.png)
*Figure 6: The temporary NAT Gateway in the Available state, and `aws --version` on the private server.*

---

### Step 5: The S3 gateway endpoint

I created a Gateway endpoint for `com.amazonaws.eu-west-1.s3`, selected `backup-vpc`, and attached it to **only `private-rt`**. The route table then showed a prefix list route (`pl-...`) pointing to the endpoint (`vpce-...`). That route keeps S3 traffic on the AWS network, with no internet and no NAT.

With the endpoint in place, I deleted `temp-nat`, waited for the state to say **Deleted**, and released its Elastic IP (an unattached Elastic IP is billed too). The `0.0.0.0/0` route in `private-rt` now shows as a blackhole, which is expected.

[![S3 endpoint route](screenshots/step-05-s3-endpoint-route.png)](screenshots/step-05-s3-endpoint-route.png)
*Figure 7: `private-rt` with the endpoint route and the blackhole route left by the deleted NAT.*

---

### Step 6: A private S3 bucket

I created `server-backup-bucket-2026` in `eu-west-1` with ACLs disabled and **Block all public access** on, with all four options ticked. Default encryption stays on.

[![Bucket permissions](screenshots/step-06-s3-bucket-permissions.png)](screenshots/step-06-s3-bucket-permissions.png)
*Figure 8: The bucket's Permissions tab with Block all public access turned on.*

---

### Step 7: IAM and write only enforcement

The EC2 role policy ([`policies/ec2-role-policy.json`](policies/ec2-role-policy.json)) allows one action on one prefix:

```json
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Action": "s3:PutObject",
    "Resource": "arn:aws:s3:::server-backup-bucket-2026/backups/*"
  }]
}
```

There is no `s3:DeleteObject`, `s3:GetObject` or `s3:ListBucket`, and in IAM anything not allowed is denied. I attached the policy to the role `ec2-backup-role` (the trust policy is in [`policies/ec2-trust-policy.json`](policies/ec2-trust-policy.json)) and attached the role to `private-app-server` through Actions > Security > Modify IAM role.

[![IAM policy and role](screenshots/step-07a-iam-policy-and-role.png)](screenshots/step-07a-iam-policy-and-role.png)
*Figure 9: The policy JSON, the role with only that policy, and the role attached to the instance. IAM pages show Global instead of a region.*

#### Proving the restriction

From the private server:

```bash
aws configure get region
echo "test backup" > /tmp/test-backup.txt
aws s3 cp /tmp/test-backup.txt s3://server-backup-bucket-2026/backups/test-backup.txt
aws s3 rm s3://server-backup-bucket-2026/backups/test-backup.txt
```

The upload printed an `upload:` line, and the delete failed with `AccessDenied`. That upload also proved the endpoint, because the NAT was already deleted.

[![Access denied test](screenshots/step-07b-iam-access-denied-test.png)](screenshots/step-07b-iam-access-denied-test.png)
*Figure 10: A successful `aws s3 cp` followed by `AccessDenied` on `aws s3 rm`.*

---

### Step 8: The data generator service

A systemd service ([`src/data-generator.service`](src/data-generator.service)) appends a timestamped line to `/var/app/data/app.log` every 30 seconds, so there is always fresh data to back up.

```ini
[Unit]
Description=Data generator that appends a timestamp every 30 seconds
After=network.target

[Service]
ExecStart=/bin/bash -c 'while true; do echo "$(date -Is) app is running" >> /var/app/data/app.log; sleep 30; done'
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
```

`Restart=always` brings it back if it stops, and `WantedBy=multi-user.target` makes it start on boot once enabled. I used `date -Is` because systemd treats `%` as special inside unit files.

```bash
sudo mkdir -p /var/app/data
sudo systemctl daemon-reload
sudo systemctl enable --now data-generator
systemctl status data-generator
tail -n 5 /var/app/data/app.log
```

[![Systemd unit](screenshots/step-08a-systemd-service.png)](screenshots/step-08a-systemd-service.png)
*Figure 11: The `data-generator.service` unit with `Restart=always` and `WantedBy=multi-user.target`.*

[![Systemd status](screenshots/step-08b-systemd-status-and-log.png)](screenshots/step-08b-systemd-status-and-log.png)
*Figure 12: `systemctl status` showing active (running), and the last lines of `app.log`.*

---

### Step 9: The backup script and cron schedule

The script ([`src/backup.sh`](src/backup.sh)) lives at `/usr/local/bin/backup.sh`:

```bash
#!/bin/bash
set -euo pipefail

BUCKET="server-backup-bucket-2026"
REGION="eu-west-1"
SRC="/var/app/data"
LOG="/var/log/backup.log"
TS=$(date +%Y-%m-%d-%H%M)
ARCHIVE="/tmp/backup-${TS}.tar.gz"
AWS="/usr/local/bin/aws"

log() {
  echo "$(date '+%F %T') $1" >> "$LOG"
}

rc=0
tar -czf "$ARCHIVE" -C "$(dirname "$SRC")" "$(basename "$SRC")" || rc=$?

if [ "$rc" -gt 1 ]; then
  log "FAILURE: tar failed with exit code $rc"
  exit 1
fi

if [ "$rc" -eq 1 ]; then
  log "WARNING: tar reported files changed during archiving, continuing"
fi

if "$AWS" s3 cp "$ARCHIVE" "s3://${BUCKET}/backups/" --region "$REGION" --only-show-errors; then
  log "SUCCESS: uploaded $(basename "$ARCHIVE") to s3://${BUCKET}/backups/"
  rm -f "$ARCHIVE"
else
  log "FAILURE: upload of $(basename "$ARCHIVE") failed"
  exit 1
fi
```

What each part is for:

- `set -euo pipefail` stops the script on any error instead of carrying on and reporting a false success.
- The archive is named `backup-YYYY-MM-DD-HHMM.tar.gz`, so every backup has a unique name.
- The upload uses the instance role, and `--region` is passed because root has no AWS config of its own.
- Success or failure, with a timestamp, goes to `/var/log/backup.log`.
- The local archive is deleted only after a successful upload.
- The data generator writes to the log while `tar` reads it, so `tar` can exit with code 1. The script treats 1 as a warning and fails only on higher codes.

I made it executable and ran it by hand first (`sudo /usr/local/bin/backup.sh`, then `cat /var/log/backup.log`). Then I scheduled it in **root's** crontab, because it writes to `/var/log`:

```
*/10 * * * * /usr/local/bin/backup.sh
```

Cron has a tiny `PATH`, so everything uses absolute paths. I verified the schedule with `sudo crontab -l`.

[![Backup script and crontab](screenshots/step-09a-backup-script-and-crontab.png)](screenshots/step-09a-backup-script-and-crontab.png)
*Figure 13: `backup.sh` and the active crontab entry (`*/10 * * * *`).*

[![Manual run and log](screenshots/step-09b-manual-backup-run.png)](screenshots/step-09b-manual-backup-run.png)
*Figure 14: A manual run of the script and the SUCCESS line in `backup.log`.*

[![Cron backups](screenshots/step-09c-cron-backups-and-log.png)](screenshots/step-09c-cron-backups-and-log.png)
*Figure 15: Cron created three or more backups in S3, each with a SUCCESS line in the log.*

---

### Step 10: The audit table in DynamoDB

The table `backup-log` uses **On demand** capacity with `backup_id` (String) as the partition key and no sort key. The key is the S3 object key, for example `backups/backup-2026-11-13-1530.tar.gz`, so every backup gets its own record. On demand capacity means an idle table costs almost nothing.

[![DynamoDB table](screenshots/step-10-dynamodb-table.png)](screenshots/step-10-dynamodb-table.png)
*Figure 16: The `backup-log` table, with its partition key and on demand capacity.*

---

### Step 11: The Lambda audit function and S3 trigger

The function `backup-audit-function` ([`src/lambda_function.py`](src/lambda_function.py)) is the starter code from the project brief:

```python
import boto3, urllib.parse

table = boto3.resource("dynamodb").Table("backup-log")

def lambda_handler(event, context):
    for rec in event["Records"]:
        key = urllib.parse.unquote_plus(rec["s3"]["object"]["key"])
        table.put_item(Item={
            "backup_id": key,
            "size_bytes": rec["s3"]["object"]["size"],
            "uploaded_at": rec["eventTime"],
            "bucket": rec["s3"]["bucket"]["name"],
        })
    return {"statusCode": 200}
```

S3 sends the function an event with a list of records. For each one, the code reads the object key, size, upload time and bucket, and writes them as one item. S3 URL encodes keys, so `unquote_plus` restores them.

#### Least privilege role

The default execution role only writes logs. I added an inline policy ([`policies/lambda-dynamodb-policy.json`](policies/lambda-dynamodb-policy.json)):

```json
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Action": "dynamodb:PutItem",
    "Resource": "arn:aws:dynamodb:eu-west-1:<ACCOUNT_ID>:table/backup-log"
  }]
}
```

The role now has exactly two policies: the AWS managed `AWSLambdaBasicExecutionRole` for CloudWatch Logs, and this one for `PutItem` on a single table.

#### The trigger

| Setting | Value |
|---|---|
| Source | S3, bucket `server-backup-bucket-2026` |
| Event type | **PUT** (`s3:ObjectCreated:Put`) |
| Prefix | `backups/` |

Only uploads made after the trigger exists create records.

[![Lambda trigger](screenshots/step-11a-lambda-s3-trigger.png)](screenshots/step-11a-lambda-s3-trigger.png)
*Figure 17: The S3 trigger with the bucket, PUT event type and `backups/` prefix.*

[![Lambda IAM policy](screenshots/step-11b-lambda-iam-policy.png)](screenshots/step-11b-lambda-iam-policy.png)
*Figure 18: The Lambda role's two policies, and the inline JSON showing `dynamodb:PutItem` on `backup-log`.*

[![DynamoDB records](screenshots/step-11c-dynamodb-records.png)](screenshots/step-11c-dynamodb-records.png)
*Figure 19: Records in `backup-log` that match the backup files in S3.*

[![CloudWatch logs](screenshots/step-11d-cloudwatch-logs.png)](screenshots/step-11d-cloudwatch-logs.png)
*Figure 20: A CloudWatch log stream showing START, END and REPORT lines for one invocation.*

---

### Step 12: Proving the endpoint replaces the NAT

With the NAT Gateway deleted, I ran this on the private server:

```bash
date
curl -m 5 https://example.com
sudo /usr/local/bin/backup.sh
sudo tail -n 3 /var/log/backup.log
```

`curl` timed out after five seconds, so the server has no internet. The backup still ran, `backup.log` showed a fresh SUCCESS line, and a new object and a new DynamoDB record appeared. The S3 gateway endpoint was carrying the traffic.

[![curl fails, backup works](screenshots/step-12a-nat-deleted-curl-fails.png)](screenshots/step-12a-nat-deleted-curl-fails.png)
*Figure 21: `curl` timing out while the backup script still succeeds.*

[![New backup in S3](screenshots/step-12b-new-backup-in-s3.png)](screenshots/step-12b-new-backup-in-s3.png)
*Figure 22: The new backup object in S3 with a matching name and time.*

---

### Step 13: Budget alert and teardown

I created a monthly cost budget of $5 named `budget alert`, with an email alert. It showed $0.00 spent but a forecast of about $6.54, because a forecast stretches a short burst of usage across the whole month and an hourly resource like a NAT Gateway inflates it.

Then I deleted everything, in the order in [Cleanup and Teardown Guide](#cleanup-and-teardown-guide), and checked that the consoles were empty. The budget stayed as part of the evidence.

[![Budget alert](screenshots/step-13a-budget-alert.png)](screenshots/step-13a-budget-alert.png)
*Figure 23: The budget list with the $5.00 limit, current spend and forecast.*

[![Empty consoles](screenshots/step-13b-empty-consoles.png)](screenshots/step-13b-empty-consoles.png)
*Figure 24: EC2, VPC, S3, Lambda and DynamoDB consoles after cleanup.*

---

## Security and Compliance Analysis

1. **Network isolation.** The app server has no public IP and cannot be reached from the internet. All access goes through the bastion, and only the bastion's security group can reach the server.
2. **No stored secrets.** There are no access keys on the server. A role supplies temporary credentials, and the private `.pem` key never leaves my laptop.
3. **Least privilege.** The server's role allows `s3:PutObject` on `backups/*` and nothing else. The Lambda role allows `dynamodb:PutItem` on one table plus CloudWatch Logs.
4. **Backup immutability from the server's side.** A compromised server cannot delete or read backups. `aws s3 rm` returns `AccessDenied`.
5. **A private bucket.** Block Public Access is on for all four settings.
6. **An audit trail the server cannot touch.** The audit record is written by a separate Lambda with its own role, so the server cannot falsify or delete it.
7. **A limit worth knowing.** The server cannot delete backups, but an administrator can. True immutability needs S3 Object Lock, listed in the improvements below.

---

## Verification and Test Results

| Requirement | Test | Result |
|---|---|---|
| App server has no public IP | Check the instance details | Only a `10.0.2.x` address |
| Access only through the bastion | SSH hop with agent forwarding | Reached the server from the bastion |
| Service runs and restarts | `systemctl status`, `tail app.log` | Active (running), a new line every 30 seconds |
| Role works | Upload to `backups/` | Upload succeeded |
| Backups cannot be deleted | `aws s3 rm` on a backup | `AccessDenied` |
| Automatic backups | Waited about 30 minutes | Three or more objects and SUCCESS lines |
| Audit trail | DynamoDB items | One record per backup, names match S3 |
| Lambda ran | CloudWatch logs | START, END and REPORT lines |
| Endpoint replaces the NAT | `curl` after deleting the NAT | `curl` timed out, the backup still uploaded |
| Cost control | Budgets and empty consoles | Budget present, all resources deleted |

`aws s3 ls` from the server also fails by design, because the role has no `s3:ListBucket`. I listed the bucket in the S3 console as an admin.

---

## Challenges and Lessons Learned

The full write ups, ordered from most to least significant, are in [docs/challenges.md](docs/challenges.md). The main ones:

1. **Could not SSH into the bastion.** My public IP had changed, so the My IP rule in `bastion-sg` no longer matched. I re-selected My IP and saved the rule.
2. **`Permission denied (publickey)` on the hop to the app server.** The connection reached the server, so the network was fine. The key was not being forwarded through the SSH agent.
3. **The Elastic IP that would not release.** The NAT Gateway was still deleting. I waited for the state to say Deleted, then released it.
4. **`tar` exiting with code 1** on a file that keeps changing, which would have killed the script.
5. **No internet after deleting the NAT**, so everything had to be installed beforehand.

More in [docs/troubleshooting.md](docs/troubleshooting.md) and [docs/design-decisions.md](docs/design-decisions.md).

---

## Cost Considerations

The expensive part of this design is the NAT Gateway, which bills by the hour while it exists, and the S3 gateway endpoint exists so that it can be deleted. A budget alert guards the account, and everything is deleted at the end. See [COST.md](COST.md) for the full breakdown by resource and how to stay safe.

---

## Cleanup and Teardown Guide

Delete in this order, because AWS refuses to delete a resource that another one still depends on:

1. Remove the backup line from root's crontab (`sudo crontab -e`).
2. Terminate `bastion-host` and `private-app-server`.
3. Confirm the NAT Gateway is deleted and release its Elastic IP.
4. Delete the S3 gateway endpoint.
5. Delete the Lambda function, then its CloudWatch log group.
6. Delete the DynamoDB table `backup-log`.
7. Empty the S3 bucket **as an admin**, then delete the bucket. The server's role cannot delete objects, by design.
8. Delete the VPC, which removes the subnets, route tables, internet gateway and security groups. Leave the default VPC alone.
9. Delete the IAM roles and the customer managed policy.
10. Delete the key pair.

Keep the budget visible for the evidence, then check the Billing page the next day.

---

## What I Would Improve in Production

| Area | Improvement | Why |
|---|---|---|
| Durability | S3 versioning and Object Lock | Makes backups immutable even against an admin or an attacker with admin rights |
| Cost | Lifecycle rules | Move old backups to cheaper storage and expire them after a retention period |
| Encryption | KMS keys and a bucket policy rejecting unencrypted or non TLS requests | Controls who can decrypt and records key use |
| Monitoring | CloudWatch alarms and SNS notifications | Failures currently go to a log nobody reads |
| Reliability | A dead letter queue on the Lambda | A failed event should not just disappear |
| Access | Systems Manager Session Manager instead of a bastion | No SSH port open anywhere |
| Operations | Terraform or CloudFormation in a CI pipeline | I built everything by clicking. A real team needs it repeatable |
| Data | A tested restore process | A backup you have never restored is only a hope |
| Audit | S3 server access logs and CloudTrail data events | Know who touched the bucket |

---

## Repository Structure

```
aws-s3-backup-pipeline/
├── README.md
├── COST.md
├── LICENSE
├── .gitignore
├── architecture/
│   └── architecture.png
├── docs/
│   ├── challenges.md
│   ├── design-decisions.md
│   └── troubleshooting.md
├── policies/
│   ├── ec2-role-policy.json
│   ├── ec2-trust-policy.json
│   └── lambda-dynamodb-policy.json
├── screenshots/
│   └── README.md          (list of expected image names)
└── src/
    ├── backup.sh
    ├── crontab.txt
    ├── data-generator.service
    └── lambda_function.py
```

---

## Credits, Author and Licence

The project brief and the starter Lambda code were provided by AltSchool Africa for the Cloud Engineering Karatu 2026 first semester exam. The implementation, scripts, documentation and troubleshooting are my own work.

**Author:** Okeke Vincent Chinonso
**LinkedIn:** <your LinkedIn URL>
**Article:** <your Medium article URL>

Licensed under the MIT Licence. See [LICENSE](LICENSE).
