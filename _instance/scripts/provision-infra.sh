#!/usr/bin/env bash
# provision-infra.sh - NOT YET IMPLEMENTED.
#
# Referenced by new-project.sh / provision.sh / teardown-project.sh. It exits
# non-zero rather than returning success, so a provisioning run stops here
# visibly instead of reporting a project as fully provisioned when its
# infrastructure was never created.
#
# Interface it must honour (callers already depend on it):
#   provision-infra.sh <project> <web|mobile|backend>
#   provision-infra.sh --teardown <project> <--archive|--destroy>
echo "NOT IMPLEMENTED: provision-infra.sh — see the header for the required interface." >&2
exit 2
