# Design decisions

Why the pipeline looks the way it does, and what I traded off.

| Decision | Why | Trade off |
|---|---|---|
| **Bastion host** in a public subnet | A single, locked down door into the private network. SSH allowed from one IP, and the app server only trusts the bastion's security group | A bastion is a server to patch and a port to protect. Session Manager removes both |
| **Agent forwarding** (`ssh -A`) | The `.pem` key never leaves my laptop | A compromised bastion could use the forwarded agent while I am connected. `ProxyJump` is a safer alternative |
| **App server in a private subnet** with no public IP | It cannot be reached from the internet at all | Needs a NAT Gateway or endpoints to reach anything |
| **Temporary NAT Gateway**, then deleted | Software had to be installed once. The NAT bills hourly, so it only lives as long as it is needed | The server cannot install updates afterwards without recreating it |
| **S3 gateway endpoint** instead of a NAT | Free, S3 only, traffic stays on the AWS network | Only covers S3 and DynamoDB. Other services would need interface endpoints |
| **IAM role** instead of access keys | No secret on disk, temporary credentials, rotation is automatic | Slightly more setup than pasting a key |
| **`s3:PutObject` on `backups/*` only** | The server can create backups but cannot delete, read or list them | I cannot verify a backup from the server. Verification is done as an admin |
| **Prefix `backups/`** | Lets the policy and the Lambda trigger target exactly the backup objects | The prefix must be identical in the policy, the script and the trigger |
| **Timestamped archive names** | Every backup has a unique key, so a new backup never overwrites an old one | Names alone do not prevent an admin from deleting objects. Object Lock does |
| **Event driven Lambda** for the audit | Runs only when a backup lands, nothing to patch, no schedule to miss | The log depends on the trigger, so a failed Lambda needs monitoring |
| **DynamoDB with on demand capacity** | Tiny, spiky workload. Idle cost is close to zero and there is nothing to size | At very high steady volume, provisioned capacity can be cheaper |
| **`backup_id` is the S3 key** | Naturally unique, and easy to match against the bucket | Overwriting the same key would overwrite the record |
| **Lambda outside the VPC** | It only talks to S3 and DynamoDB, which it can reach over the AWS network | A function that must reach private resources would need to live in the VPC |
| **Single availability zone** | Keeps a learning project simple and cheap | A real system should span at least two zones |
| **Root's crontab** | The script writes to `/var/log` | A dedicated service user with write access to one log file is cleaner |
