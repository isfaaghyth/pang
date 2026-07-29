#!/usr/bin/env bash
# gen-secrets.sh - print fresh secrets for this instance's .env.
# Values are NEW, never derived from the personal instance's.
set -euo pipefail
echo "COUCHDB_PASSWORD=$(openssl rand -hex 16)"
echo "N8N_ENCRYPTION_KEY=$(openssl rand -hex 24)"
echo
echo "# Paste into ~/ippang/_instance/.env, then chmod 600 .env"
echo "# N8N_ENCRYPTION_KEY must stay STABLE for the life of this instance -"
echo "# it decrypts saved n8n credentials."
