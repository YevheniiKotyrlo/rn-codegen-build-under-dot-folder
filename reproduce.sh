#!/usr/bin/env bash
# Builds react-native's Node packages in two clones of main, one below a dot-folder (work/.dot/) and one below none
# (work/plain/): `yarn build` in packages/react-native-codegen (its scripts/build.js), then the root `yarn build`
# (scripts/build/build.js). In each clone it counts the .js sources the codegen build logs as copied rather than
# compiled, and the built .js files a CommonJS parse rejects (check-js.cjs).
#
# Needs: git, Node.js with Yarn 1 and GNU timeout (gtimeout on macOS). REPRO_REF=<branch or tag> clones another ref
# than main; REPRO_WORK=<folder> works there in place of work/, and must itself sit below no dot-folder.
#
# Exits 1 while a build in the clone below the dot-folder leaves more files the parse rejects than the same build in
# the other clone, 0 once both builds leave as many in each clone, and 2 when a step fails before that check.
set -uo pipefail

ref=${REPRO_REF:-main}
dist_folders=(packages/community-cli-plugin/dist packages/debugger-shell/dist packages/dev-middleware/dist
  packages/metro-config/dist packages/react-native-compatibility-check/dist)

# Ends the run as inconclusive; given a step's log, prints its last 40 lines first.
inconclusive() {
  if (($# > 1)); then
    echo "last 40 lines of $2:"
    tail -n 40 "$2"
  fi
  echo "SUMMARY: inconclusive: $1"
  exit 2
}

# The current folder as native programs read it: in Git Bash on Windows, git and node do not read bash's own
# spelling (/d/...), so there it comes from `pwd -W`.
native_pwd() {
  pwd -W 2> /dev/null || pwd
}

here=$(cd "$(dirname "$0")" && native_pwd) || inconclusive "cannot enter the reproducer's folder"
work=${REPRO_WORK:-$here/work}
rm -rf "$work" || inconclusive "cannot clear $work"
mkdir -p "$work" || inconclusive "cannot make $work"
work=$(cd "$work" && native_pwd) || inconclusive "cannot enter $work"
[[ $work != */.* ]] || inconclusive "the work folder $work sits below a dot-folder; run from another folder"

if command -v timeout > /dev/null 2>&1; then
  deadline=timeout
elif command -v gtimeout > /dev/null 2>&1; then
  deadline=gtimeout
else
  inconclusive "needs GNU timeout (gtimeout on macOS: brew install coreutils)"
fi

# Runs a command for at most $1 seconds, logging to $2: on the deadline it gets TERM, and KILL 30 seconds later.
# Names the step's failure, its deadline or its exit status, with its log.
step() {
  local seconds=$1 log=$2 name=$3
  shift 3
  "$deadline" -k 30 "$seconds" "$@" > "$log" 2>&1
  local status=$?
  if ((status == 124 || status == 137)); then
    inconclusive "$name did not finish within $seconds seconds" "$log"
  elif ((status != 0)); then
    inconclusive "$name exited $status" "$log"
  fi
}

host=$(uname -srm) || inconclusive "uname failed"
node_version=$(node --version) || inconclusive "node --version failed"
yarn_version=$(yarn --version) || inconclusive "yarn --version failed"
echo "host: $host; node $node_version; yarn $yarn_version"

# Parses a clone's built .js files; prints check-js.cjs's lines and leaves the rejection count in $rejected.
rejected=0
check() {
  local clone=$1 label=$2 output
  shift 2
  output=$(node "$here/check-js.cjs" "$clone" "$@") || inconclusive "check-js.cjs failed in $clone: $output"
  echo "$label: $output"
  rejected=$(sed -n -E '1s/.* ([0-9]+) rejected .*/\1/p' <<< "$output") || inconclusive "cannot read: $output"
  [[ -n $rejected ]] || inconclusive "check-js.cjs printed no count: $output"
}

labels=(.dot plain)
codegen_rejected=()
root_rejected=()
codegen_copied=()
for i in 0 1; do
  label=${labels[i]}
  clone=$work/$label/react-native
  logs=$work/$label-logs
  mkdir -p "$logs" || inconclusive "cannot make $logs"
  step 1200 "$logs/clone.log" "git clone ($label)" \
    git clone --quiet --depth 1 --branch "$ref" https://github.com/react/react-native.git "$clone"
  sha=$(git -C "$clone" rev-parse HEAD) || inconclusive "cannot read the commit of $clone"
  echo "$label: react-native $ref at $sha, cloned into $label/react-native"
  step 1800 "$logs/yarn-install.log" "yarn install ($label)" \
    yarn --cwd "$clone" install --frozen-lockfile --non-interactive

  # 1. packages/react-native-codegen: `yarn build` logs each source file it compiles or copies.
  step 600 "$logs/codegen-build.log" "yarn build in packages/react-native-codegen ($label)" \
    yarn --cwd "$clone/packages/react-native-codegen" build
  sources=$(grep -c -E 'src[/\\][^ ]+\.js ' "$logs/codegen-build.log")
  copied=$(grep -c -E 'src[/\\][^ ]+\.js .*\(copy\)' "$logs/codegen-build.log")
  echo "$label: packages/react-native-codegen yarn build: $copied of the $sources src .js files it logs copied, not compiled"
  codegen_copied[i]=$copied
  first_copy=$(grep -m 1 -o -E 'src[/\\][^ ]+\.js [^ ]+ lib[/\\][^ ]+\.js \(copy\)' "$logs/codegen-build.log")
  [[ -z $first_copy ]] || echo "  first: $first_copy"
  check "$clone" "$label" packages/react-native-codegen/lib
  codegen_rejected[i]=$rejected
  check "$clone" "$label" packages/react-native-codegen/lib/cli/combine/combine-js-to-schema-cli.js

  # 2. The root `yarn build`: scripts/build/build.js builds the packages scripts/build/config.js lists into dist/.
  step 600 "$logs/root-build.log" "root yarn build ($label)" yarn --cwd "$clone" build
  check "$clone" "$label" "${dist_folders[@]}"
  root_rejected[i]=$rejected
done

codegen_result="codegen lib: ${codegen_rejected[0]} rejected below .dot/, ${codegen_rejected[1]} below plain/"
root_result="root build dist: ${root_rejected[0]} rejected below .dot/, ${root_rejected[1]} below plain/"
if ((codegen_copied[1] > 0)); then
  inconclusive "the codegen build below no dot-folder copies ${codegen_copied[1]} .js sources too; $codegen_result"
fi
if ((codegen_rejected[0] > codegen_rejected[1] || root_rejected[0] > root_rejected[1])); then
  echo "SUMMARY: react-native $ref ${sha:0:10}: below a dot-folder the builds leave .js files Node cannot parse;" \
    "$codegen_result; $root_result"
  exit 1
fi
if ((codegen_rejected[0] < codegen_rejected[1] || root_rejected[0] < root_rejected[1])); then
  inconclusive "the clone below no dot-folder leaves more rejected files; $codegen_result; $root_result"
fi
echo "SUMMARY: react-native $ref ${sha:0:10}: the builds leave the same files below a dot-folder as below none;" \
  "$codegen_result; $root_result"
exit 0
