# Troubleshooting

A quick lookup. The full stories are in [challenges.md](challenges.md).

| Symptom | Likely cause | Fix |
|---|---|---|
| SSH to the bastion fails or times out | Your public IP changed, or no internet gateway route | Choose My IP again in `bastion-sg`, check `public-rt` |
| SSH to the bastion says connection refused | Outdated public IP, or the instance is not fully booted | Copy the current public IP from the console, wait for 2/2 status checks |
| `Permission denied (publickey)` on the second hop | The key is not in the SSH agent, or a different key pair | `ssh-add` the key, reconnect with `ssh -A`, check both instances use the same key pair |
| `apt update` hangs on the private server | NAT missing from `private-rt`, or created in the wrong subnet | Create the NAT in the public subnet and add the route |
| Elastic IP will not release | NAT Gateway still deleting, or IP still associated | Wait for `Deleted`, disassociate if needed, release again |
| `Unable to locate credentials` | Role not attached to the instance | Modify IAM role on the instance |
| Upload `AccessDenied` | Wrong bucket name in the policy, or key not under `backups/` | Fix the policy ARN |
| Upload hangs | Endpoint missing from `private-rt`, or wrong region | Check the `pl-` route and `aws configure get region` |
| Cron does not run | Relative paths, or entry in the wrong user's crontab | Use absolute paths, use `sudo crontab -e`, check `grep CRON /var/log/syslog` |
| `bad interpreter` when running the script | Windows line endings or smart quotes | Retype the file in `nano` or run `dos2unix` |
| No DynamoDB records | Trigger prefix or event type wrong, or a missing permission | Check the trigger, read the Lambda CloudWatch logs |
| `AccessDeniedException` in Lambda logs | Inline policy ARN wrong | Check region, account ID and table name |
| Old uploads have no records | The trigger only fires for new uploads | Upload a new file after the trigger exists |
| `aws sts get-caller-identity` hangs | STS is not reachable through the S3 gateway endpoint | Expected after the NAT is deleted, test with an S3 upload instead |
