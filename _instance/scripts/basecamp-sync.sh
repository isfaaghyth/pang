#!/usr/bin/env bash
# basecamp-sync.sh - NOT YET IMPLEMENTED.
#
# Referenced by new-project.sh / provision.sh / teardown-project.sh. It exits
# non-zero rather than returning success, so a provisioning run stops here
# visibly instead of reporting a project as fully provisioned when its
# infrastructure was never created.
#
# Interface it must honour (callers already depend on it):
#   basecamp-sync.sh ensure-project <project> <platform>
#   basecamp-sync.sh move-card <project> <status> [preview_url]
#   basecamp-sync.sh archive-project <project>
echo "NOT IMPLEMENTED: basecamp-sync.sh — see the header for the required interface." >&2
exit 2
