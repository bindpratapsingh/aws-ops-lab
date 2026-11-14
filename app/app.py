import os, time
from flask import Flask, jsonify

app = Flask(__name__)
SLOW_FLAG = "/tmp/slow_mode"  # drill switch: create this file to slow the site

@app.route("/")
def home():
    if os.path.exists(SLOW_FLAG):
        time.sleep(4)          # pretend a dependency is slow
    return "Status: OK - demo service\n"

@app.route("/health")
def health():
    return jsonify(status="ok", time=time.time())
