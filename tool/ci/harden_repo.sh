#!/usr/bin/env bash
# Applies the repository settings the workflows rely on. Safe to run again.
# Needs `gh` signed in as the repository's admin.
#
#  - Actions: only GitHub's own and google-github-actions/auth, pinned by SHA;
#    every outside contributor's run waits for approval.
#  - Environments "store-upload" and "production": only for v* tags, and only
#    after the owner approves. The store secrets live there, not in the repo.
#  - main: pull requests with green checks, no force pushes or deletion.
#  - v* tags: only an admin can create, move or delete them.
set -euo pipefail

REPO=${1:-edwinrubio/SocialMaker}
api() { gh api -H 'X-GitHub-Api-Version: 2022-11-28' "$@"; }
put() { api -X PUT "$1" --input - >/dev/null; }

owner_id=$(api "repos/$REPO" --jq .owner.id)

put "repos/$REPO/actions/permissions" \
  <<<'{"enabled":true,"allowed_actions":"selected","sha_pinning_required":true}'
put "repos/$REPO/actions/permissions/selected-actions" \
  <<<'{"github_owned_allowed":true,"verified_allowed":false,"patterns_allowed":["google-github-actions/auth@*"]}'
put "repos/$REPO/actions/permissions/workflow" \
  <<<'{"default_workflow_permissions":"read","can_approve_pull_request_reviews":false}'
put "repos/$REPO/actions/permissions/fork-pr-contributor-approval" \
  <<<'{"approval_policy":"all_external_contributors"}'

api -X PUT "repos/$REPO/vulnerability-alerts" >/dev/null
api -X PUT "repos/$REPO/automated-security-fixes" >/dev/null
api -X PUT "repos/$REPO/private-vulnerability-reporting" >/dev/null

for environment in store-upload production; do
  put "repos/$REPO/environments/$environment" <<EOF_JSON
{"reviewers":[{"type":"User","id":$owner_id}],"prevent_self_review":false,"can_admins_bypass":false,
 "deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}
EOF_JSON
  policies="repos/$REPO/environments/$environment/deployment-branch-policies"
  if [ "$(api "$policies" --jq '[.branch_policies[].name] | index("v*") != null')" != true ]; then
    api -X POST "$policies" -f name='v*' -f type=tag >/dev/null
  fi
done

ruleset() { # name; JSON on stdin
  local id
  id=$(api "repos/$REPO/rulesets" --jq ".[] | select(.name == \"$1\") | .id")
  if [ -n "$id" ]; then
    put "repos/$REPO/rulesets/$id"
  else
    api -X POST "repos/$REPO/rulesets" --input - >/dev/null
  fi
}

ruleset main <<'EOF_JSON'
{"name":"main","target":"branch","enforcement":"active",
 "conditions":{"ref_name":{"include":["~DEFAULT_BRANCH"],"exclude":[]}},
 "rules":[
  {"type":"deletion"},{"type":"non_fast_forward"},
  {"type":"pull_request","parameters":{"required_approving_review_count":0,"dismiss_stale_reviews_on_push":true,
   "require_code_owner_review":false,"require_last_push_approval":false,"required_review_thread_resolution":true}},
  {"type":"required_status_checks","parameters":{"strict_required_status_checks_policy":true,"required_status_checks":[
   {"context":"Analyze and test"},{"context":"Android build"},{"context":"iOS build"},
   {"context":"Secret scan"},{"context":"Dependency review"},
   {"context":"CodeQL (actions)"},{"context":"CodeQL (java-kotlin)"}]}}]}
EOF_JSON

# actor 5 is the built-in "admin" repository role.
ruleset release-tags <<'EOF_JSON'
{"name":"release-tags","target":"tag","enforcement":"active",
 "bypass_actors":[{"actor_id":5,"actor_type":"RepositoryRole","bypass_mode":"always"}],
 "conditions":{"ref_name":{"include":["refs/tags/v*"],"exclude":[]}},
 "rules":[{"type":"creation"},{"type":"update"},{"type":"deletion"}]}
EOF_JSON

echo "Settings applied to $REPO"
