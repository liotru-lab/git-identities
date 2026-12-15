# Shared identity logic. Identities loaded from a config file.
# Sourced (no shebang) by starship.sh, git-identity, gitclone, gitinit.

IDENTITIES_FILE="${IDENTITIES_FILE:-$HOME/.config/git-identity/identities}"
PROFILES_FILE="${PROFILES_FILE:-$HOME/.config/git-identity/profiles}"

typeset -gA ALIAS_TO_EMAIL ALIAS_TO_HOST EMAIL_TO_ALIAS HOST_TO_ALIAS ALIAS_TO_GHUSER
typeset -gA EMAIL_TO_ALIASES HOST_TO_ALIASES
typeset -ga ALIASES_ORDERED

# Load the identities table: "<alias> <email> <ssh-host> [gh-user]" per line.
# The 4th column (gh-user) is optional; only gitinit --create needs it.
#
# Several aliases may legitimately share an email and/or ssh-host (e.g. two
# GitHub accounts reached as the same user over github.com). So besides the
# single-value reverse maps (kept FIRST-wins for a sensible default), we also
# keep the full, order-preserving candidate lists EMAIL_TO_ALIASES /
# HOST_TO_ALIASES — detect_identity uses those to label and to decide mismatch.
_load_identities() {
  ALIAS_TO_EMAIL=(); ALIAS_TO_HOST=()
  EMAIL_TO_ALIAS=(); HOST_TO_ALIAS=()
  EMAIL_TO_ALIASES=(); HOST_TO_ALIASES=()
  ALIAS_TO_GHUSER=()
  ALIASES_ORDERED=()
  [[ -f "$IDENTITIES_FILE" ]] || return
  local line
  local -a fields
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%%\#*}"
    line="${line##[[:space:]]##}"
    line="${line%%[[:space:]]##}"
    [[ -z "$line" ]] && continue
    fields=( ${=line} )
    local alias="${fields[1]:-}" email="${fields[2]:-}" host="${fields[3]:-}" ghuser="${fields[4]:-}"
    [[ -z "$alias" || -z "$email" || -z "$host" ]] && continue
    ALIAS_TO_EMAIL[$alias]="$email"
    ALIAS_TO_HOST[$alias]="$host"
    # Single maps: first definition wins (don't let a later shared line clobber).
    [[ -z "${EMAIL_TO_ALIAS[$email]-}" ]] && EMAIL_TO_ALIAS[$email]="$alias"
    [[ -z "${HOST_TO_ALIAS[$host]-}"  ]] && HOST_TO_ALIAS[$host]="$alias"
    # Candidate lists: every alias, in definition order (space-separated).
    EMAIL_TO_ALIASES[$email]="${EMAIL_TO_ALIASES[$email]:+${EMAIL_TO_ALIASES[$email]} }$alias"
    HOST_TO_ALIASES[$host]="${HOST_TO_ALIASES[$host]:+${HOST_TO_ALIASES[$host]} }$alias"
    [[ -n "$ghuser" ]] && ALIAS_TO_GHUSER[$alias]="$ghuser"
    ALIASES_ORDERED+=("$alias")
  done < "$IDENTITIES_FILE"
}

email_to_alias()  { echo "${EMAIL_TO_ALIAS[$1]-}";  }
host_to_alias()   { echo "${HOST_TO_ALIAS[$1]-}";   }
alias_to_email()  { echo "${ALIAS_TO_EMAIL[$1]-}";  }
alias_to_host()   { echo "${ALIAS_TO_HOST[$1]-}";   }
alias_to_ghuser() { echo "${ALIAS_TO_GHUSER[$1]-}"; }

# Pick a label from a candidate list: the preferred alias ($1) if it's one of
# the candidates ($2..), else the first candidate (empty if none).
_pick_alias() {
  local prefer="$1"; shift
  if [[ -n "$prefer" ]]; then
    local a
    for a in "$@"; do [[ "$a" == "$prefer" ]] && { print -r -- "$prefer"; return; }; done
  fi
  print -r -- "${1-}"
}

# Parse SSH host from "git@HOST:owner/repo[.git]". Empty if HTTPS or no URL.
parse_remote_host() {
  if [[ "$1" =~ ^git@([^:]+): ]]; then
    echo "${match[1]}"
  fi
}

# Parse the owner (org/user) from a remote URL. Handles:
#   git@host:owner/repo[.git]            (scp-like SSH)
#   ssh://git@host[:port]/owner/repo     (ssh URL)
#   https://host/owner/repo[.git]        (HTTPS)
# Empty if it can't be determined.
parse_remote_owner() {
  local url="$1"
  if [[ "$url" =~ ^git@[^:]+:([^/]+)/ ]]; then
    echo "${match[1]}"
  elif [[ "$url" =~ ^(ssh|https?|git)://[^/]+/([^/]+)/ ]]; then
    echo "${match[2]}"
  fi
}

# Parse the repo name (basename, no trailing .git) from a remote URL. Same URL
# shapes as parse_remote_owner. Empty if it can't be determined.
parse_remote_repo() {
  local url="$1" rpath=""
  if [[ "$url" =~ ^git@[^:]+:(.+)$ ]]; then
    rpath="${match[1]}"
  elif [[ "$url" =~ ^(ssh|https?|git)://[^/]+/(.+)$ ]]; then
    rpath="${match[2]}"
  fi
  [[ -z "$rpath" ]] && return
  rpath="${rpath%.git}"
  echo "${rpath:t}"
}

# Match a path against the profiles file (first match wins). Sets the globals
# pf_alias / pf_owner (both empty when nothing matches) and pf_pattern (the raw
# matched glob, for callers that want to detect a catch-all). Shared by
# gitclone, gitinit and detect_identity's owner-drift check.
match_profile() {
  pf_alias=""; pf_owner=""; pf_pattern=""
  [[ -f "$PROFILES_FILE" ]] || return
  local check_path="$1" line
  local -a fields
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%%\#*}"
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [[ -z "$line" ]] && continue
    fields=( ${=line} )
    local pat="${fields[1]:-}" ali="${fields[2]:-}" own="${fields[3]:-}"
    local raw="${fields[1]:-}"
    pat="${pat/#\~/$HOME}"
    [[ -z "$pat" || -z "$ali" ]] && continue
    case "$check_path" in
      ${~pat}) pf_alias="$ali"; pf_owner="$own"; pf_pattern="$raw"; return ;;
    esac
  done < "$PROFILES_FILE"
}

# Print the raw pattern (1st field) of the LAST rule in profiles, or empty.
# By convention the catch-all rule is last, so callers compare a match's
# pf_pattern against this to tell "matched only the catch-all."
last_profile_pattern() {
  [[ -f "$PROFILES_FILE" ]] || return
  local line last=""
  local -a fields
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%%\#*}"
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [[ -z "$line" ]] && continue
    fields=( ${=line} )
    [[ -n "${fields[1]:-}" ]] && last="${fields[1]}"
  done < "$PROFILES_FILE"
  print -r -- "$last"
}

# Detect identity for a repo. Optional path arg (default ".").
# Sets: ID_EMAIL, ID_E_ALIAS, ID_REMOTE, ID_HOST, ID_H_ALIAS, ID_STATE
#       ID_OWNER, ID_EXPECTED_OWNER, ID_OWNER_STATE
# ID_STATE in { ok, mismatch, warn-no-email, warn-no-remote, warn-https,
#               warn-unknown-email, warn-unknown-host, warn-unknown-both }
# ID_OWNER_STATE in { ok, drift, unknown } — the org/owner on disk vs the owner
# the profiles file declares for this path. Orthogonal to ID_STATE: a repo can
# be identity-ok yet owner-drift (right key/email, wrong GitHub org). 'ok' also
# means "no expectation" (no matching profile, or its owner column is blank).
detect_identity() {
  local repo_dir="${1:-.}"
  ID_EMAIL=$(git -C "$repo_dir" config user.email 2>/dev/null || true)
  ID_REMOTE=$(git -C "$repo_dir" remote get-url origin 2>/dev/null || true)
  ID_HOST=$(parse_remote_host "$ID_REMOTE")

  # The path's profile rule names the intended alias — the tie-breaker when an
  # email/host is shared by several identities. Compute it once (also drives the
  # owner-drift check below).
  local top pf_pref=""
  top=$(git -C "$repo_dir" rev-parse --show-toplevel 2>/dev/null || true)
  if [[ -n "$top" ]]; then match_profile "$top"; pf_pref="$pf_alias"
  else pf_alias=""; pf_owner=""; pf_pattern=""; fi

  # Candidate aliases implied by the email and by the host (either may be shared
  # by several identities). Label with the profile's alias when it's a
  # candidate, else the first-defined one.
  local -a e_cands h_cands
  e_cands=( ${=EMAIL_TO_ALIASES[$ID_EMAIL]:-} )
  h_cands=( ${=HOST_TO_ALIASES[$ID_HOST]:-} )
  ID_E_ALIAS=$(_pick_alias "$pf_pref" "${e_cands[@]}")
  ID_H_ALIAS=$(_pick_alias "$pf_pref" "${h_cands[@]}")

  if   [[ -z "$ID_EMAIL"  ]]; then ID_STATE=warn-no-email
  elif [[ -z "$ID_REMOTE" ]]; then ID_STATE=warn-no-remote
  elif [[ -z "$ID_HOST"   ]]; then ID_STATE=warn-https
  elif [[ ${#e_cands} -eq 0 && ${#h_cands} -eq 0 ]]; then ID_STATE=warn-unknown-both
  elif [[ ${#e_cands} -eq 0 ]]; then ID_STATE=warn-unknown-email
  elif [[ ${#h_cands} -eq 0 ]]; then ID_STATE=warn-unknown-host
  else
    # Compare candidate SETS, not single labels: it's ok when the email's and
    # host's alias sets share a member (so a shared email/host is never a false
    # mismatch). Label the overlap with the profile alias when it's in it.
    local common=""
    if [[ -n "$pf_pref" ]] && (( ${e_cands[(I)$pf_pref]} )) && (( ${h_cands[(I)$pf_pref]} )); then
      common="$pf_pref"
    else
      local a
      for a in "${e_cands[@]}"; do (( ${h_cands[(I)$a]} )) && { common="$a"; break; }; done
    fi
    if [[ -n "$common" ]]; then ID_STATE=ok; ID_E_ALIAS="$common"; ID_H_ALIAS="$common"
    else ID_STATE=mismatch
    fi
  fi

  # Owner drift: compare the remote's owner against the profile-declared owner
  # for this repo's top-level path (match_profile already ran on $top above).
  ID_OWNER=$(parse_remote_owner "$ID_REMOTE")
  ID_EXPECTED_OWNER="$pf_owner"
  ID_OWNER_STATE=ok
  # GitHub owner names are case-insensitive (github.com/Qnary == /qnary), so
  # compare case-folded — only a genuinely different owner counts as drift.
  if [[ -n "$ID_EXPECTED_OWNER" && -n "$ID_REMOTE" ]]; then
    if   [[ -z "$ID_OWNER" ]];                             then ID_OWNER_STATE=unknown
    elif [[ "${(L)ID_OWNER}" != "${(L)ID_EXPECTED_OWNER}" ]]; then ID_OWNER_STATE=drift
    fi
  fi
}

_load_identities
