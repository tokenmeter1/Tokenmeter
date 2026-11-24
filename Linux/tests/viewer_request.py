#!/usr/bin/env python3
"""One request to a Tokenmeter service as a paired viewer, signed the way the apps sign (App/MeshViewers.swift).

    viewer_request.py METHOD URL VIEWER_ID TOKEN [BODY]
    viewer_request.py --cookie COOKIE METHOD URL

Prints the status code on the first line, then the body.
"""
import hashlib, hmac, sys, time, urllib.error, urllib.parse, urllib.request

args = sys.argv[1:]
cookie = None
if args[0] == "--cookie":
    cookie, args = args[1], args[2:]
method, url = args[0], args[1]
request = urllib.request.Request(url, method=method, data=(args[4].encode() if len(args) > 4 else None))
if cookie is not None:
    request.add_header("Cookie", "tm_viewer=" + cookie)
else:
    viewer, token = args[2], args[3]
    parts = urllib.parse.urlsplit(url)
    target = (parts.path or "/") + ("?" + parts.query if parts.query else "")
    stamp = str(int(time.time()))
    message = "\n".join([method.upper(), target, stamp, viewer])
    request.add_header("x-tokenmeter-viewer", viewer)
    request.add_header("x-tokenmeter-time", stamp)
    request.add_header("x-tokenmeter-sign", hmac.new(token.encode(), message.encode(), hashlib.sha256).hexdigest())
try:
    with urllib.request.urlopen(request, timeout=15) as answer:
        print(answer.status)
        print(answer.read().decode(errors="replace"))
except urllib.error.HTTPError as error:
    print(error.code)
    print(error.read().decode(errors="replace"))
