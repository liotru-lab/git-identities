# Exercises detect_identity()'s full 8-state decision matrix against real repos.
# We build one repo per state and assert ID_STATE (plus a couple of derived vars).
# All identity values are synthetic (see test/lib/fixtures.zsh).

() {
  local h; h=$(make_home)
  export HOME="$h"
  export IDENTITIES_FILE="$h/.config/git-identity/identities"
  source "$h/.config/git-identity/lib.sh"

  local root; root=$(_mktemp_dir)

  mkrepo "$root/ok"          dev@acme.test     git@ssh-acme:o/r.git
  mkrepo "$root/mismatch"    dev@acme.test     git@ssh-globex:o/r.git
  mkrepo "$root/no-email"    ""                git@ssh-acme:o/r.git
  mkrepo "$root/no-remote"   dev@acme.test     ""
  mkrepo "$root/https"       dev@acme.test     https://github.com/o/r.git
  mkrepo "$root/unk-email"   stranger@x.test   git@ssh-acme:o/r.git
  mkrepo "$root/unk-host"    dev@acme.test     git@ssh-nope:o/r.git
  mkrepo "$root/unk-both"    stranger@x.test   git@ssh-nope:o/r.git

  describe "detect_identity: state matrix"
  detect_identity "$root/ok";        assert_eq "ok"                "ok"                 "$ID_STATE"
  detect_identity "$root/mismatch";  assert_eq "mismatch"          "mismatch"           "$ID_STATE"
  detect_identity "$root/no-email";  assert_eq "warn-no-email"     "warn-no-email"      "$ID_STATE"
  detect_identity "$root/no-remote"; assert_eq "warn-no-remote"    "warn-no-remote"     "$ID_STATE"
  detect_identity "$root/https";     assert_eq "warn-https"        "warn-https"         "$ID_STATE"
  detect_identity "$root/unk-email"; assert_eq "warn-unknown-email" "warn-unknown-email" "$ID_STATE"
  detect_identity "$root/unk-host";  assert_eq "warn-unknown-host" "warn-unknown-host"  "$ID_STATE"
  detect_identity "$root/unk-both";  assert_eq "warn-unknown-both" "warn-unknown-both"  "$ID_STATE"

  describe "detect_identity: derived vars"
  detect_identity "$root/ok"
  assert_eq "email alias resolved" "acme"     "$ID_E_ALIAS"
  assert_eq "host alias resolved"  "acme"     "$ID_H_ALIAS"
  assert_eq "host parsed"          "ssh-acme" "$ID_HOST"
  detect_identity "$root/mismatch"
  assert_eq "mismatch keeps both aliases" "acme/globex" "$ID_E_ALIAS/$ID_H_ALIAS"

  unset IDENTITIES_FILE
}

# Shared email+host across identities: the label must follow the path's profile
# rule, not the last-defined alias, and a shared email/host is never a false
# mismatch (compare candidate SETS, not single labels).
() {
  local h; h=$(make_home)
  export HOME="$h"
  export IDENTITIES_FILE="$h/.config/git-identity/identities"
  export PROFILES_FILE="$h/.config/git-identity/profiles"

  # primary + shared deliberately share BOTH email and ssh-host; primary is
  # defined first. globex is unrelated. (Reproduces the real gmail/firnasx case.)
  cat > "$IDENTITIES_FILE" <<'IDS'
primary   dev@dup.test     ssh-dup      gh-primary
shared    dev@dup.test     ssh-dup      gh-shared
globex    dev@globex.test  ssh-globex   gh-globex
IDS

  local root; root=$(_mktemp_dir); root=${root:A}
  cat > "$PROFILES_FILE" <<PRO
$root/pri/**   primary   o
$root/sha/**   shared    o
PRO
  source "$h/.config/git-identity/lib.sh"

  mkrepo "$root/pri/r"  dev@dup.test  git@ssh-dup:o/r.git      # profile → primary
  mkrepo "$root/sha/r"  dev@dup.test  git@ssh-dup:o/r.git      # profile → shared
  mkrepo "$root/none/r" dev@dup.test  git@ssh-dup:o/r.git      # no profile → first-wins
  mkrepo "$root/mis/r"  dev@dup.test  git@ssh-globex:o/r.git   # shared email, globex host

  describe "detect_identity: shared email+host labels by the path's profile"
  detect_identity "$root/pri/r"
  assert_eq "pri path → ok"              "ok"      "$ID_STATE"
  assert_eq "pri path → email alias"     "primary" "$ID_E_ALIAS"
  assert_eq "pri path → host alias"      "primary" "$ID_H_ALIAS"
  detect_identity "$root/sha/r"
  assert_eq "sha path → ok"              "ok"      "$ID_STATE"
  assert_eq "sha path → labelled shared" "shared"  "$ID_E_ALIAS"
  assert_eq "sha path → host alias too"  "shared"  "$ID_H_ALIAS"

  describe "detect_identity: shared, no profile → first-defined (not last)"
  detect_identity "$root/none/r"
  assert_eq "no profile → ok"             "ok"      "$ID_STATE"
  assert_eq "no profile → first-defined"  "primary" "$ID_E_ALIAS"

  describe "detect_identity: shared email is not a false mismatch"
  detect_identity "$root/none/r"
  assert_eq "overlapping sets → ok" "ok" "$ID_STATE"
  detect_identity "$root/mis/r"
  assert_eq "truly disjoint sets → mismatch"  "mismatch"       "$ID_STATE"
  assert_eq "mismatch labels email vs host"   "primary/globex" "$ID_E_ALIAS/$ID_H_ALIAS"

  unset IDENTITIES_FILE PROFILES_FILE
}
