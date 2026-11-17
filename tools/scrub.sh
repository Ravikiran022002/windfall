#!/usr/bin/env bash
# Remove secrets from text before it is stored in evidence/ or committed (stdin -> stdout).
# Flags (32 hex), build passphrases (xxxxx-xxxxx-xxxxx-xxxxx), DATABASE_URL passwords,
# private-key bodies, bearer tokens.
sed -u -E \
  -e 's/\b[0-9a-f]{32}\b/<REDACTED-32HEX>/g' \
  -e 's/\b[a-z2-9]{5}-[a-z2-9]{5}-[a-z2-9]{5}-[a-z2-9]{5}\b/<REDACTED-PASS>/g' \
  -e 's#(postgres://[^:]+:)[^@]+@#\1<REDACTED>@#g' \
  -e 's/(Bearer )[A-Za-z0-9._-]+/\1<REDACTED>/g' \
  -e '/-----BEGIN [A-Z ]*PRIVATE KEY-----/,/-----END [A-Z ]*PRIVATE KEY-----/c\<REDACTED PRIVATE KEY>'
