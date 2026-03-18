import json
import datetime
import os


def handler(event, context):
    try:
        return {
            "statusCode": 200,
            "headers": {"Content-Type": "application/json"},
            "body": json.dumps({
                "time": datetime.datetime.now().isoformat(),
                "region": os.environ.get("AWS_REGION", "unknown")
            })
        }
    except Exception as e:
        return {
            "statusCode": 500,
            "headers": {"Content-Type": "application/json"},
            "body": json.dumps({
                "error": str(e)
            })
        }
