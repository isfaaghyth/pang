#!/usr/bin/env bash
# config-loading shim — parses agents.yaml via python3 or yq, fallback to agents.conf

_load_config() {
  local root_dir="$1"
  local yaml_file="$root_dir/agents.yaml"
  local conf_file="$root_dir/agents.conf"

  if [[ -f "$yaml_file" ]]; then
    # Load via python3 (universally available)
    eval "$(python3 - "$yaml_file" <<'PY'
import sys, os

yaml_file = sys.argv[1]

def parse_yaml(path):
    data = {}
    path_stack = [] # (indent, dict)
    path_stack.append((-1, data))
    
    with open(path) as f:
        for line in f:
            line_no_comment = line.split('#')[0]
            if not line_no_comment.strip():
                continue
            
            indent = len(line_no_comment) - len(line_no_comment.lstrip())
            stripped = line_no_comment.strip()
            
            if ':' not in stripped:
                continue
                
            k, v = stripped.split(':', 1)
            k = k.strip()
            v = v.strip().strip("'").strip('"')
            
            while path_stack and path_stack[-1][0] >= indent:
                path_stack.pop()
                
            parent = path_stack[-1][1]
            
            if v:
                parent[k] = v
            else:
                new_dict = {}
                parent[k] = new_dict
                path_stack.append((indent, new_dict))
                
    return data

try:
    try:
        import yaml
        with open(yaml_file) as f:
            data = yaml.safe_load(f) or {}
    except ImportError:
        data = parse_yaml(yaml_file)
except Exception:
    data = {}

inst = data.get('instance', 'ippang')
orch = data.get('orchestrator') if isinstance(data.get('orchestrator'), dict) else {}
proj = data.get('project') if isinstance(data.get('project'), dict) else {}
models = data.get('models') if isinstance(data.get('models'), dict) else {}
svc = data.get('services') if isinstance(data.get('services'), dict) else {}
ws = data.get('workspace') if isinstance(data.get('workspace'), dict) else {}
net = data.get('network') if isinstance(data.get('network'), dict) else {}

home = os.environ.get('HOME', '')

print(f"export INSTANCE='{inst}'")
print(f"export ENGINEER_NAME='{orch.get('name', 'engineer')}'")
print(f"export ENGINEER_MODEL='{orch.get('model', '')}'")
print(f"export ENGINEER_SUBAGENT_MODEL='{orch.get('subagent_model', '')}'")
print(f"export ENGINEER_PORT='{orch.get('port', '8646')}'")

if orch.get('confirm_gate') == 'true' or orch.get('confirm_gate') is True:
    print("export ENGINEER_CONFIRM_GATE='1'")
else:
    print("export ENGINEER_CONFIRM_GATE=''")

print(f"export PROJECT_PROFILE_PREFIX='{proj.get('profile_prefix', 'eng-')}'")
print(f"export PROJECT_MODEL='{proj.get('model', '')}'")

pr_min = proj.get('port_range', ['8650', '8699'])
if isinstance(pr_min, list) and len(pr_min) >= 2:
    print(f"export PROJECT_PORT_MIN='{pr_min[0]}'")
    print(f"export PROJECT_PORT_MAX='{pr_min[1]}'")
elif isinstance(pr_min, str) and '[' in pr_min:
    clean_p = pr_min.strip('[]').replace('"', '').replace("'", "").split(',')
    if len(clean_p) >= 2:
        print(f"export PROJECT_PORT_MIN='{clean_p[0].strip()}'")
        print(f"export PROJECT_PORT_MAX='{clean_p[1].strip()}'")

print(f"export PLANNER_MODEL='{models.get('planner', '')}'")
print(f"export BUILDER_MODEL='{models.get('builder', '')}'")
print(f"export DESIGNER_MODEL='{models.get('designer', '')}'")
print(f"export QA_MODEL='{models.get('qa', '')}'")
print(f"export SECURITY_MODEL='{models.get('security', '')}'")
print(f"export INFRA_MODEL='{models.get('infra', '')}'")
print(f"export ASSISTANT_MODEL='{models.get('assistant', '')}'")

couch = svc.get('couchdb') if isinstance(svc.get('couchdb'), dict) else {}
qdr = svc.get('qdrant') if isinstance(svc.get('qdrant'), dict) else {}
ntfy_svc = svc.get('ntfy') if isinstance(svc.get('ntfy'), dict) else {}

print(f"export COUCHDB_URL='{couch.get('url', '')}'")
print(f"export LIVESYNC_ENG_DB='{couch.get('database', 'ippang')}'")
print(f"export QDRANT_URL='{qdr.get('url', '')}'")
print(f"export ENG_COLLECTION='{qdr.get('collection', 'vault_project')}'")
print(f"export NTFY_LOCAL_URL='{ntfy_svc.get('url', '')}'")

raw_root = str(ws.get('root', '')).replace('$HOME', home)
raw_projects = str(ws.get('projects', f"{raw_root}/projects")).replace('$HOME', home)
raw_vault = str(ws.get('vault', '')).replace('$HOME', home)
raw_p_vault = str(ws.get('personal_vault', '')).replace('$HOME', home)
print(f"export IPPANG_ROOT='{raw_root}'")
print(f"export PROJECTS_DIR='{raw_projects}'")
print(f"export ENG_VAULT='{raw_vault}'")
print(f"export PERSONAL_VAULT='{raw_p_vault}'")

pub = net.get('public_hosts') if isinstance(net.get('public_hosts'), dict) else {}
path_ing = net.get('path_ingress') if isinstance(net.get('path_ingress'), dict) else {}
print(f"export COUCH_PUBLIC_HOST='{pub.get('couchdb', '')}'")
print(f"export NTFY_PUBLIC_HOST='{pub.get('ntfy', '')}'")
print(f"export HERMES_DASHBOARD_PUBLIC_HOST='{pub.get('hermes_dashboard', '')}'")
print(f"export PATH_INGRESS_ENDPOINT_DOMAIN='{path_ing.get('endpoint_domain', 'endpoint.projects.ghiath.id')}'")
print(f"export PATH_INGRESS_ADMIN_DOMAIN='{path_ing.get('admin_domain', 'admin.projects.ghiath.id')}'")
print(f"export PATH_INGRESS_USER_DOMAIN='{path_ing.get('user_domain', 'projects.ghiath.id')}'")
print(f"export PREVIEW_DOMAIN='{net.get('preview_domain', '')}'")
print(f"export KEIROUTER_BASE_URL='{net.get('keirouter_base_url', '')}'")
print(f"export COMPOSE_PROJECT_NAME='{net.get('compose_project', 'ippang')}'")
print(f"export DOCKER_NETWORK='{net.get('private_network', '')}'")
print(f"export SHARED_INGRESS_NETWORK='{net.get('ingress_network', '')}'")
PY
)"
  elif [[ -f "$conf_file" ]]; then
    # shellcheck source=../agents.conf
    source "$conf_file"
  else
    echo "Error: Neither agents.yaml nor agents.conf found in $root_dir" >&2
    exit 1
  fi
}
