# Challenges and how I fixed them

These are the problems I ran into, ordered from the most significant to the least. Each one follows the same format: what happened, why it mattered, and the fix.

---

## 1. Could not SSH into the bastion

**What happened**
My SSH connection from my laptop to the bastion failed.

**Why it mattered**
The bastion is the only way into the private network. Nothing else in the project could be done until I could connect.

**The fix**
I checked the bastion's security group, `bastion-sg`, and confirmed it had an inbound rule for SSH, port 22, with the source set to **My IP**. My public IP had changed, because many internet providers change it often. I clicked **Edit inbound rules**, chose **My IP** again, and saved. I also checked the bastion was running and that I was using its current public IP.

**Lesson**
If SSH to the bastion suddenly stops working, check your IP in `bastion-sg` first.

---

## 2. `Permission denied (publickey)` on the hop to the app server

**What happened**
I was logged in to the bastion and ran `ssh ubuntu@10.0.2.63` to reach the private app server. It replied `Permission denied (publickey)`.

**Why it mattered**
The app server has no public IP, so this hop is the only way to reach it. I could not install the AWS CLI, attach the role or run any later step until it worked.

The error was also a clue. "Permission denied" is not a timeout, so the connection reached the app server and my security groups and routes were fine. The problem was authentication: the app server did not accept a key I offered.

**The fix**
<!-- TODO: confirm this matches what you actually did -->
The `.pem` file lives only on my laptop, so the key has to be forwarded to the bastion through the SSH agent. I loaded the key into the agent, reconnected with agent forwarding, and confirmed the key was present on the bastion before the second hop:

```bash
ssh-add ~/.ssh/my-keypair.pem
ssh-add -l
ssh -A ubuntu@<bastion-public-ip>
ssh-add -l          # on the bastion: the forwarded key should be listed
ssh ubuntu@10.0.2.63
```

If it still fails, check that the app server was launched with the same key pair as the bastion.

**Lesson**
`-i` only supplies the key for the first hop. For the second hop the key has to be in the agent. And "timed out" points at the network, while "Permission denied (publickey)" points at the key.

---

## 3. The Elastic IP that would not release

**What happened**
After deleting the NAT Gateway, releasing its Elastic IP failed with "Cannot be released with association IDs".

**Why it mattered**
An Elastic IP that is not released keeps billing, and it blocked a cleanup step.

**The fix**
The NAT Gateway was still shutting down in the background, and the address stays attached until the NAT's state says **Deleted**. I waited, refreshed, and released it. If it stays attached after that, disassociate it first and then release it.

![The Elastic IP release error](../screenshots/challenge-elastic-ip-release-error.png)

**Lesson**
Check the state, not only whether you clicked delete.

---

## 4. `tar` failing on a file that keeps changing

**What happened**
The data generator writes to `app.log` every 30 seconds, so `tar` can exit with code 1 ("file changed as we read it").

**Why it mattered**
With `set -euo pipefail`, that exit code would kill `backup.sh` even though the archive was fine, so backups would fail at random.

**The fix**
The script captures the exit code with `rc=0` and `|| rc=$?`. Code 1 logs a WARNING and continues. Only codes above 1 count as a real failure.

**Lesson**
Strict error handling is good, but you still have to handle the errors you expect.

---

## 5. Planning for a server with no internet

**What happened**
Once the NAT was deleted, the private server could not run `apt`, and commands that call services outside the S3 endpoint, such as `aws sts get-caller-identity`, would hang.

**Why it mattered**
Anything not installed in time could not be installed later.

**The fix**
I installed `unzip` and the AWS CLI v2 while the NAT still existed, and confirmed with `aws --version` and `which aws` before deleting it. After that I tested with S3 uploads instead of STS calls.

**Lesson**
Install and verify everything you need before you remove the way out.

---

## 6. The region missing from the IAM screenshots

**What happened**
The project wants the region visible in every screenshot, but IAM pages show **Global**.

**Why it mattered**
It put evidence for the IAM items at risk.

**The fix**
I paired each IAM screenshot with an EC2, S3 or Lambda page that shows Europe (Ireland), and added a caption saying IAM is a global service.

---

## 7. Cron that kept running

**What happened**
Cron created a backup every 10 minutes, so DynamoDB held more than 50 records by the time I looked. The console line "Items returned: 50 ... Retrieve next page" was confusing.

**Why it mattered**
The bucket and the table kept growing, and the extra objects had to be emptied during cleanup.

**The fix**
That status line only means one page holds 50 items and there are more to load. I removed the cron entry as soon as I had my evidence.

---

## 8. A budget forecast that looked alarming

**What happened**
The budget showed $0.00 spent but a forecast of about $6.54 against a $5.00 limit (130.82%, in red).

**Why it mattered**
It looked like a billing problem.

**The fix**
A forecast is an estimate that stretches a short burst of usage across the month, and an hourly NAT Gateway inflates it. I confirmed the NAT was deleted and the Elastic IP released, and kept the budget visible as evidence.

---

## 9. A trigger only fires for new uploads

**What happened**
The `test-backup.txt` from Part 2 was uploaded before the Lambda trigger existed, so it never got a DynamoDB record.

**Why it mattered**
It could look like the Lambda was broken.

**The fix**
S3 triggers only react to uploads made after they are created. I counted only backups made after the trigger existed as evidence, and let cron produce at least three new ones.
