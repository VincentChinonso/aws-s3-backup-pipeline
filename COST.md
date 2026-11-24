# Cost Considerations

This project is cheap if you clean up, and surprisingly expensive if you forget a NAT Gateway. This page explains what costs money, how I kept the bill under control, and how to stay safe if you rebuild it.

> I have not copied prices into this file, because AWS prices change and differ by region. Check the current numbers for `eu-west-1` on the [AWS pricing pages](https://aws.amazon.com/pricing/) and the [AWS Pricing Calculator](https://calculator.aws/).

## What costs money

| Resource | How it is billed | Risk | How I handled it |
|---|---|---|---|
| **NAT Gateway** | Hourly while it exists, plus a charge per GB processed | **High.** The biggest cost in this design | Created only to install the AWS CLI, then deleted straight away |
| **Elastic IP** | Billed when it is public and unattached, or attached to a resource that bills for public IPv4 | Medium. Easy to forget | Released right after the NAT was deleted |
| **EC2 instances (2)** | Hourly per instance while running, plus attached EBS storage | Medium | Used `t3.micro`, terminated both at the end |
| **S3 gateway endpoint** | Free | None | Used instead of the NAT for S3 traffic |
| **S3 bucket** | Storage per GB plus requests | Low for tiny archives. Grows with every backup | Stopped cron after collecting evidence, then emptied and deleted the bucket |
| **DynamoDB (on demand)** | Per read and write request, plus storage | Very low | On demand capacity, so an idle table costs almost nothing |
| **Lambda** | Per request and per millisecond of run time | Very low at this scale | Short function that only runs when a backup lands |
| **CloudWatch Logs** | Per GB ingested and stored | Low | Deleted the log group during cleanup |
| **Public IPv4 address** | Billed per hour for public IPv4 addresses in use | Low but real | The bastion's public IP exists only while the bastion runs |
| **AWS Budgets** | The first budgets are free | None | Kept as the alert |

## The cost decisions in this design

1. **A temporary NAT Gateway, then an endpoint.** The private server needed the internet once, to install the AWS CLI. A NAT Gateway solves that, but it bills by the hour and opens a path to the whole internet. The S3 gateway endpoint is free and reaches only S3, so the NAT was deleted as soon as the endpoint existed.
2. **On demand DynamoDB.** The audit table is tiny and spiky, so paying per request beats reserving capacity.
3. **Event driven Lambda.** Nothing runs between backups, so there is nothing to pay for in idle time.
4. **A short life.** The whole project can be built, proven and deleted in a few hours.

## Budget alert

I created the alert before relying on any hourly resource:

1. Billing and Cost Management > Budgets > Create budget.
2. Use the simplified template for a **Monthly cost budget**.
3. Set the amount (I used $5), add your email, and name it.

My budget list showed **$0.00 spent** but a **forecast of about $6.54** against the $5.00 limit, in red at 130.82%. A forecast is only an estimate. It stretches a short burst of usage across the whole month, and an hourly resource like a NAT Gateway makes it look worse than the real bill. The real spend stayed at zero.

## Stay safe if you rebuild this

- Create the budget alert **first**.
- Delete the NAT Gateway the moment the CLI is installed, then release its Elastic IP.
- Stop the cron job once you have your evidence, because it adds an object and a record every 10 minutes.
- Follow the [cleanup order in the README](README.md#cleanup-and-teardown-guide), and screenshot the empty consoles.
- Check the **Billing** page the next day. Charges can appear with a delay.
- Check other regions if you ever launched anything there by mistake.
