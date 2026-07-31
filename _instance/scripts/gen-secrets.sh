#!/usr/bin/env bash
# gen-secrets.sh - print fresh secrets for this instance's .env.
# Values are NEW, never derived from the personal instance's.
set -euo pipefail
echo "COUCHDB_PASSWORD=$(openssl rand -hex 16)"
echo
echo "# Paste into ~/ippang/_instance/.env, then chmod 600 .env"
