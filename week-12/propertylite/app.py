import os
from decimal import Decimal
import boto3
from flask import Flask, jsonify, request

app = Flask(__name__)
AWS_REGION = os.environ.get("AWS_REGION", "us-west-1")
TABLE_NAME = os.environ.get("DYNAMODB_TABLE", "Properties")
APP_VERSION = os.environ.get("APP_VERSION", "1.0-blue")

dynamodb = boto3.resource("dynamodb", region_name=AWS_REGION)
table = dynamodb.Table(TABLE_NAME)

def clean_decimals(obj):
    if isinstance(obj, list):
        return [clean_decimals(i) for i in obj]
    if isinstance(obj, dict):
        return {k: clean_decimals(v) for k, v in obj.items()}
    if isinstance(obj, Decimal):
        return int(obj) if obj % 1 == 0 else float(obj)
    return obj

def load_properties():
    resp = table.scan(Limit=50)
    return clean_decimals(resp.get("Items", []))

@app.route("/health")
def health():
    return jsonify(status="ok", version=APP_VERSION)

@app.route("/properties")
def list_properties():
    city = request.args.get("city")
    rows = load_properties()
    if city:
        rows = [r for r in rows if r.get("L_City", "").lower() == city.lower()]
    return jsonify(rows[:50])

@app.route("/properties/<listing_id>")
def get_property(listing_id):
    resp = table.get_item(Key={"L_ListingID": listing_id})
    item = resp.get("Item")
    if not item:
        return jsonify(error="not found"), 404
    return jsonify(clean_decimals(item))

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080)