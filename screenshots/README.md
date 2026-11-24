# Evidence screenshots

The README embeds these images by file name. Add each redacted screenshot here using **exactly** the names below and the figures will appear.

## Before you commit an image

Git keeps history, so a leaked secret stays in the repo even after the file is deleted. Check that every image has:

- no access keys, secret keys or `.pem` contents
- no instance metadata credentials
- no AWS account ID (blur the 12 digit number in ARNs and in the console header)
- the region visible wherever the console shows one (IAM pages show Global, which is expected)

Keep each image under about 1 MB.

## File names

| File | Shows | Figure |
|---|---|---|
| `step-01a-vpc-resource-map.png` | VPC resource map | 1 |
| `step-01b-route-tables.png` | Public and private route tables | 2 |
| `step-02-security-group-rules.png` | Inbound rules of `bastion-sg` and `app-sg` | 3 |
| `step-03a-app-server-no-public-ip.png` | App server with no public IPv4 | 4 |
| `step-03b-ssh-hop.png` | SSH through the bastion to the private server | 5 |
| `step-04-nat-gateway-and-cli.png` | NAT Gateway available, and `aws --version` | 6 |
| `step-05-s3-endpoint-route.png` | `private-rt` with the `pl-` route to the endpoint | 7 |
| `step-06-s3-bucket-permissions.png` | Bucket with Block all public access on | 8 |
| `step-07a-iam-policy-and-role.png` | Policy JSON, role permissions, role on the instance | 9 |
| `step-07b-iam-access-denied-test.png` | Upload works, `aws s3 rm` is denied | 10 |
| `step-08a-systemd-service.png` | The `data-generator.service` unit | 11 |
| `step-08b-systemd-status-and-log.png` | `systemctl status` and `app.log` | 12 |
| `step-09a-backup-script-and-crontab.png` | `backup.sh` and `crontab -l` | 13 |
| `step-09b-manual-backup-run.png` | Manual run and `backup.log` | 14 |
| `step-09c-cron-backups-and-log.png` | Cron backups in S3 and `backup.log` | 15 |
| `step-10-dynamodb-table.png` | `backup-log` table settings | 16 |
| `step-11a-lambda-s3-trigger.png` | S3 trigger configuration | 17 |
| `step-11b-lambda-iam-policy.png` | Lambda role policies and inline JSON | 18 |
| `step-11c-dynamodb-records.png` | DynamoDB records beside the S3 listing | 19 |
| `step-11d-cloudwatch-logs.png` | CloudWatch log stream for one invocation | 20 |
| `step-12a-nat-deleted-curl-fails.png` | `curl` fails, backup still uploads | 21 |
| `step-12b-new-backup-in-s3.png` | New backup object in S3 | 22 |
| `step-13a-budget-alert.png` | Budget alert | 23 |
| `step-13b-empty-consoles.png` | Empty EC2, VPC, S3, Lambda and DynamoDB consoles | 24 |
| `challenge-elastic-ip-release-error.png` | The Elastic IP release error | used in `docs/challenges.md` |
