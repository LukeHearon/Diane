#!/usr/bin/env python3
"""Append text to an existing native Google Doc, in place.

Resolves the target by Doc ID or Doc URL (title lookup is intentionally
disabled — the OAuth token holds only the `documents` scope, no Drive read),
then issues a Docs API batchUpdate insertText at the end of the body. The file
keeps its ID, link, and revision history.

First run opens a browser (Safari is fine) for one-time OAuth consent and caches
a refresh token in token.json next to this script.

Usage:
    gdoc_append.py <doc-id | doc-url> "text to append"
    gdoc_append.py --file <path> <doc-id | url>   # append file contents
    echo "text" | gdoc_append.py <doc-id | url> -  # append from stdin
"""
import argparse
import os
import re
import sys

from google.auth.transport.requests import Request
from google.oauth2.credentials import Credentials
from google_auth_oauthlib.flow import InstalledAppFlow
from googleapiclient.discovery import build

HERE = os.path.dirname(os.path.abspath(__file__))
SECRETS = os.path.join(HERE, ".secrets")
CLIENT_SECRET = os.path.join(SECRETS, "gdocs_oauth_client.json")
TOKEN = os.path.join(SECRETS, "gdocs_token.json")
SCOPES = [
    "https://www.googleapis.com/auth/documents",
]

DOC_ID_RE = re.compile(r"/document/d/([a-zA-Z0-9_-]+)")


def creds():
    c = None
    if os.path.exists(TOKEN):
        c = Credentials.from_authorized_user_file(TOKEN, SCOPES)
    if not c or not c.valid:
        if c and c.expired and c.refresh_token:
            c.refresh(Request())
        else:
            if not os.path.exists(CLIENT_SECRET):
                sys.exit(f"Missing {CLIENT_SECRET}. Download OAuth client secret there first.")
            flow = InstalledAppFlow.from_client_secrets_file(CLIENT_SECRET, SCOPES)
            c = flow.run_local_server(port=0)
        os.makedirs(SECRETS, exist_ok=True)
        with open(TOKEN, "w") as f:
            f.write(c.to_json())
    return c


def resolve_doc_id(ref):
    m = DOC_ID_RE.search(ref)
    if m:
        return m.group(1)
    # Bare ID: long, no spaces, id-ish charset.
    if " " not in ref and len(ref) > 25 and re.fullmatch(r"[a-zA-Z0-9_-]+", ref):
        return ref
    sys.exit(f"Could not parse a Doc ID from {ref!r}. Pass a Doc URL or ID "
             "(title lookup is disabled by design).")


def append(docs, doc_id, text):
    req = [{
        "insertText": {
            "endOfSegmentLocation": {"segmentId": ""},
            "text": text,
        }
    }]
    docs.documents().batchUpdate(documentId=doc_id, body={"requests": req}).execute()


def main():
    ap = argparse.ArgumentParser(description="Append text to an existing Google Doc.")
    ap.add_argument("ref", help="Doc ID or Doc URL")
    ap.add_argument("text", nargs="?", help='Text to append (or "-" for stdin)')
    ap.add_argument("--file", help="Append the contents of this file")
    ap.add_argument("--no-newline", action="store_true",
                    help="Do not prepend a newline before the appended text")
    args = ap.parse_args()

    if args.file:
        with open(args.file) as f:
            text = f.read()
    elif args.text == "-" or args.text is None and not sys.stdin.isatty():
        text = sys.stdin.read()
    elif args.text is not None:
        text = args.text
    else:
        ap.error("provide text, --file, or pipe via stdin")

    if not args.no_newline and not text.startswith("\n"):
        text = "\n" + text

    c = creds()
    docs = build("docs", "v1", credentials=c)
    doc_id = resolve_doc_id(args.ref)
    append(docs, doc_id, text)
    print(f"Appended {len(text)} chars to https://docs.google.com/document/d/{doc_id}/edit")


if __name__ == "__main__":
    main()
