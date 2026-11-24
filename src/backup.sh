#!/bin/bash
# backup.sh
# Archives /var/app/data and uploads it to S3 under backups/.
# Runs as root from cron. AWS credentials come from the EC2 instance role,
# so no access keys are stored on the server.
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

# Create the archive. tar exits with 1 if a file changed while being read
# (the data generator writes every 30 seconds), which is not a real failure.
rc=0
tar -czf "$ARCHIVE" -C "$(dirname "$SRC")" "$(basename "$SRC")" || rc=$?

if [ "$rc" -gt 1 ]; then
  log "FAILURE: tar failed with exit code $rc"
  exit 1
fi

if [ "$rc" -eq 1 ]; then
  log "WARNING: tar reported files changed during archiving, continuing"
fi

# Upload, then remove the local archive only if the upload succeeded.
if "$AWS" s3 cp "$ARCHIVE" "s3://${BUCKET}/backups/" --region "$REGION" --only-show-errors; then
  log "SUCCESS: uploaded $(basename "$ARCHIVE") to s3://${BUCKET}/backups/"
  rm -f "$ARCHIVE"
else
  log "FAILURE: upload of $(basename "$ARCHIVE") failed"
  exit 1
fi
