#!/usr/bin/env bash
# Remove secrets and host-identifying data from text before it is stored in evidence/
# or committed (stdin -> stdout). Redacts: flags (32 hex), build passphrases
# (xxxxx-xxxxx-xxxxx-xxxxx), DATABASE_URL passwords, private-key bodies, bearer
# tokens, and host home paths/usernames (box accounts developer/windmill/builder kept).
exec perl -pe '
  BEGIN { $| = 1; $u = $ENV{SCRUB_HOST_USER} // $ENV{USER} // ""; }
  s/\b[0-9a-f]{32}\b/<REDACTED-32HEX>/g;
  s/\b[a-z2-9]{5}-[a-z2-9]{5}-[a-z2-9]{5}-[a-z2-9]{5}\b/<REDACTED-PASS>/g;
  s#(postgres://[^:\s]+:)[^@\s]+@#$1<REDACTED>@#g;
  s/(Bearer )[A-Za-z0-9._-]+/$1<REDACTED>/g;
  s#/home/(?!(?:developer|windmill|builder)\b)[^/\s\x27"]+#/home/<host-user>#g;
  if ($u ne "" && $u !~ /^(root|developer|windmill|builder)$/) { s/\b\Q$u\E\b/<host-user>/g; }
  if (/-----BEGIN [A-Z ]*PRIVATE KEY-----/) { $inkey = 1; $_ = "<REDACTED PRIVATE KEY>\n"; next; }
  if ($inkey) { $inkey = 0 if /-----END [A-Z ]*PRIVATE KEY-----/; $_ = ""; next; }
'
