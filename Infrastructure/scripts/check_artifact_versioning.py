import json
import subprocess
import sys


def main():
    try:
        bucket = json.load(sys.stdin)["bucket"]
        result = subprocess.run(
            ["aws", "s3api", "get-bucket-versioning", "--bucket", bucket, "--region", "us-east-1", "--output", "json"],
            check=True,
            capture_output=True,
            text=True,
        )
        status = json.loads(result.stdout).get("Status", "Disabled")
        print(json.dumps({"status": status}))
    except (KeyError, ValueError, OSError, subprocess.CalledProcessError):
        print("Cannot read artifact bucket versioning; verify the bucket, AWS CLI credentials and s3:GetBucketVersioning permission.", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()