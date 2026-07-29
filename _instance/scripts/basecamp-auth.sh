#!/usr/bin/env bash
# basecamp-auth.sh - NOT YET IMPLEMENTED.
#
# Referenced by new-project.sh / provision.sh / teardown-project.sh. It exits
# non-zero rather than returning success, so a provisioning run stops here
# visibly instead of reporting a project as fully provisioned when its
# infrastructure was never created.
#
# Interface it must honour (callers already depend on it):
#   basecamp-auth.sh   # one-time OAuth, writes BASECAMP_REFRESH_TOKEN to .env
echo "NOT IMPLEMENTED: basecamp-auth.sh — see the header for the required interface." >&2
exit 2
