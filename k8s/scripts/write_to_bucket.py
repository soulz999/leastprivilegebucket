"""Write a file to the team bucket from the pod, using IRSA.

boto3 reads AWS_ROLE_ARN and AWS_WEB_IDENTITY_TOKEN_FILE by itself.
"""
import base64
import json
import os
import sys

import boto3
from botocore.exceptions import ClientError

BUCKET = "claude-lab-data-1eab861a"
KEY = "hello.txt"

# The token's issuer must match the OIDC provider registered in IAM.
token = open(os.environ["AWS_WEB_IDENTITY_TOKEN_FILE"]).read().strip()
claims = json.loads(base64.urlsafe_b64decode(token.split(".")[1] + "=="))
print("token iss:", claims["iss"])
print("token sub:", claims["sub"])
print("token aud:", claims["aud"])

try:
    print("caller   :", boto3.client("sts").get_caller_identity()["Arn"])

    s3 = boto3.client("s3")
    s3.put_object(Bucket=BUCKET, Key=KEY, Body=b"hello from claude-lab/s3-demo\n")
    print(f"wrote s3://{BUCKET}/{KEY}")

    print("read back:", s3.get_object(Bucket=BUCKET, Key=KEY)["Body"].read().decode().strip())
    print("keys     :", [o["Key"] for o in s3.list_objects_v2(Bucket=BUCKET).get("Contents", [])])
except ClientError as e:
    print("FAILED:", e.response["Error"]["Code"], "-", e.response["Error"]["Message"])
    sys.exit(1)
