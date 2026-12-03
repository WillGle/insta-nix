set -euo pipefail

# Test double for flatpak. It records every argv and persists only synthetic
# state under FAKE_FLATPAK_STATE. It never touches a real installation.
state="${FAKE_FLATPAK_STATE:?}"
log="${FAKE_FLATPAK_LOG:?}"
scope="system"
args=()
for arg in "$@"; do
  case "$arg" in
    --user)
      scope="user"
      ;;
    --system)
      scope="system"
      ;;
    *)
      args+=("$arg")
      ;;
  esac
done

printf '%s %s\n' "$scope" "${args[*]}" >>"$log"

command="${args[0]:-}"
case "$command" in
  remotes)
    if [ -f "$state/remotes.tsv" ]; then
      awk -F '\t' -v s="$scope" '$1 == s { print $2 "\t" $3 }' "$state/remotes.tsv"
    fi
    ;;
  list)
    kind="app"
    for arg in "${args[@]}"; do
      case "$arg" in
        --app)
          kind="app"
          ;;
        --runtime)
          kind="runtime"
          ;;
      esac
    done
    if [ -f "$state/installed.tsv" ]; then
      awk -F '\t' -v s="$scope" -v k="$kind" \
        '$1 == s && $2 == k { print $3 "\t" $4 }' "$state/installed.tsv"
    fi
    ;;
  remote-add)
    if [ -f "$state/fail-remote-add" ]; then
      echo "SECRET-REMOTE-ADD-MARKER" >&2
      exit 1
    fi
    name=""
    url=""
    for ((i = 1; i < ${#args[@]}; i++)); do
      case "${args[$i]}" in
        --if-not-exists)
          ;;
        *)
          if [ -z "$name" ]; then
            name="${args[$i]}"
          elif [ -z "$url" ]; then
            url="${args[$i]}"
          fi
          ;;
      esac
    done
    case "$url" in
      *flathub.flatpakrepo)
        url="https://dl.flathub.org/repo/"
        ;;
    esac
    mkdir -p "$state"
    printf '%s\t%s\t%s\n' "$scope" "$name" "$url" >>"$state/remotes.tsv"
    ;;
  install)
    if [ -f "$state/fail-install" ]; then
      echo "SECRET-INSTALL-MARKER" >&2
      exit 1
    fi
    kind="app"
    remote=""
    ref=""
    for ((i = 1; i < ${#args[@]}; i++)); do
      case "${args[$i]}" in
        --app)
          kind="app"
          ;;
        --runtime)
          kind="runtime"
          ;;
        --noninteractive | --assumeyes)
          ;;
        *)
          if [ -z "$remote" ]; then
            remote="${args[$i]}"
          elif [ -z "$ref" ]; then
            ref="${args[$i]}"
          fi
          ;;
      esac
    done
    id="${ref%%//*}"
    branch="${ref#*//}"
    mkdir -p "$state"
    printf '%s\t%s\t%s/x86_64/%s\t%s\n' \
      "$scope" "$kind" "$id" "$branch" "$remote" >>"$state/installed.tsv"
    ;;
  *)
    echo "unexpected fake flatpak command: ${args[*]}" >&2
    exit 1
    ;;
esac
