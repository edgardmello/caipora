#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  ./scripts/ship.sh [options]

End-to-end release helper for Caipora:
  1. Runs `swift test` in the current checkout (unless `--skip-tests`)
  2. Commits pending changes (prompting for branch/PR vs direct main if needed)
  3. On a branch: pushes, opens a PR against `main`, optionally waits for checks,
     merges the PR to `main`, and fast-forwards local `main`
  4. On `main`: fast-forwards and pushes `main`
  5. Builds release `Caipora.app` from `main` and replaces `/Applications/Caipora.app`

Options:
  -m, --message <msg>    Commit message (prompts interactively if dirty and omitted)
  --branch <name>        When on `main`, create and switch to `<name>` before commit/PR
  --direct-main          When on `main`, commit and push directly to `main` (no PR)
  --pr-title <title>     Pull request title (defaults to commit summary / `--fill`)
  --wait-checks          Wait for GitHub Actions checks before merging the PR
  --skip-tests           Skip running `swift test`
  --skip-git             Skip git/PR/merge steps; only build & install current checkout
  --no-launch            Pass `--no-launch` to `./build.sh install`
  --version <vX.Y.Z>     Pass `--version` to `./build.sh install`
  --patch                Pass `--patch` to `./build.sh install`
  --minor                Pass `--minor` to `./build.sh install`
  --major                Pass `--major` to `./build.sh install`
  --dry-run              Print commands that would run without making changes
  -h, --help             Show this help
EOF
}

commit_msg=""
new_branch=""
direct_main=false
pr_title=""
wait_checks=false
skip_tests=false
skip_git=false
dry_run=false
install_args=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    -m|--message)
      [[ -n "${2:-}" ]] || { echo "$1 requires a commit message" >&2; exit 1; }
      commit_msg="$2"
      shift
      ;;
    --message=*)
      commit_msg="${1#*=}"
      ;;
    --branch)
      [[ -n "${2:-}" ]] || { echo "--branch requires a branch name" >&2; exit 1; }
      new_branch="$2"
      shift
      ;;
    --branch=*)
      new_branch="${1#*=}"
      ;;
    --direct-main)
      direct_main=true
      ;;
    --pr-title)
      [[ -n "${2:-}" ]] || { echo "--pr-title requires a title" >&2; exit 1; }
      pr_title="$2"
      shift
      ;;
    --pr-title=*)
      pr_title="${1#*=}"
      ;;
    --wait-checks)
      wait_checks=true
      ;;
    --skip-tests)
      skip_tests=true
      ;;
    --skip-git)
      skip_git=true
      ;;
    --no-launch|--patch|--minor|--major)
      install_args+=("$1")
      ;;
    --version)
      [[ -n "${2:-}" ]] || { echo "--version requires a value like v1.5.0" >&2; exit 1; }
      install_args+=("--version" "$2")
      shift
      ;;
    --version=*)
      install_args+=("$1")
      ;;
    --dry-run)
      dry_run=true
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage
      exit 1
      ;;
  esac
  shift
done

if [[ -n "$new_branch" && "$direct_main" == true ]]; then
  echo "--branch and --direct-main cannot be used together." >&2
  exit 1
fi

run_cmd() {
  if [[ "$dry_run" == true ]]; then
    printf '[dry-run]'
    printf ' %q' "$@"
    printf '\n'
  else
    "$@"
  fi
}

parse_github_repo() {
  local url="$1"
  url="${url%.git}"
  case "$url" in
    https://github.com/*)
      echo "${url#https://github.com/}"
      ;;
    http://github.com/*)
      echo "${url#http://github.com/}"
      ;;
    ssh://git@github.com/*)
      echo "${url#ssh://git@github.com/}"
      ;;
    git@github.com:*)
      echo "${url#git@github.com:}"
      ;;
    *)
      echo ""
      ;;
  esac
}

find_main_worktree() {
  local fallback="$1" current_wt="" line
  while IFS= read -r line; do
    case "$line" in
      "worktree "*)
        current_wt="${line#worktree }"
        ;;
      "branch refs/heads/main")
        echo "$current_wt"
        return 0
        ;;
      "")
        current_wt=""
        ;;
    esac
  done < <(git worktree list --porcelain)
  echo "$fallback"
}

is_tty() {
  [[ -t 0 && -t 1 ]]
}

work_root="$(git rev-parse --show-toplevel)"
cd "$work_root"

branch="$(git rev-parse --abbrev-ref HEAD)"
if [[ "$branch" == "HEAD" ]]; then
  echo "Detached HEAD is not supported. Checkout a branch or main first." >&2
  exit 1
fi

origin_url="$(git remote get-url origin 2>/dev/null || true)"
origin_repo="$(parse_github_repo "$origin_url")"
if [[ -z "$origin_repo" && "$skip_git" != true ]]; then
  echo "Could not determine GitHub owner/repo from origin remote: '$origin_url'" >&2
  exit 1
fi

main_worktree="$(find_main_worktree "$work_root")"
build_root="$work_root"
merged_pr_url=""

if [[ "$skip_tests" != true ]]; then
  echo "==> Running tests (swift test)..."
  run_cmd swift test
fi

if [[ "$skip_git" != true ]]; then
  dirty_status="$(git status --porcelain)"

  if [[ -n "$dirty_status" && "$branch" == "main" ]]; then
    if [[ -n "$new_branch" ]]; then
      echo "==> Creating branch $new_branch from main..."
      run_cmd git checkout -b "$new_branch"
      branch="$new_branch"
    elif [[ "$direct_main" == true ]]; then
      :
    elif is_tty; then
      echo ""
      echo "You are on 'main' with uncommitted changes:"
      git status -s
      echo ""
      echo "How do you want to ship these changes?"
      echo "  1) Create a branch, open PR, and merge into main (recommended)"
      echo "  2) Commit and push directly to main"
      read -r -p "Choose [1]: " ship_choice || exit 1
      ship_choice="${ship_choice:-1}"
      case "$ship_choice" in
        1)
          default_slug="edgardmello/update-$(date +%Y%m%d-%H%M)"
          read -r -p "Branch name [$default_slug]: " entered_branch || exit 1
          new_branch="${entered_branch:-$default_slug}"
          run_cmd git checkout -b "$new_branch"
          branch="$new_branch"
          ;;
        2)
          direct_main=true
          ;;
        *)
          echo "Invalid choice '$ship_choice'." >&2
          exit 1
          ;;
      esac
    else
      echo "On 'main' with uncommitted changes in non-interactive mode. Pass --branch <name> or --direct-main." >&2
      exit 1
    fi
  elif [[ -n "$new_branch" && "$branch" != "main" ]]; then
    echo "Already on branch '$branch'; ignoring --branch $new_branch is not safe. Switch to main or omit --branch." >&2
    exit 1
  fi

  if [[ -n "$dirty_status" ]]; then
    echo "==> Working tree changes:"
    git status -s
    if [[ -z "$commit_msg" ]]; then
      if is_tty; then
        while [[ -z "${commit_msg//[[:space:]]/}" ]]; do
          read -r -p "Commit message: " commit_msg || exit 1
        done
      else
        echo "Uncommitted changes require -m / --message in non-interactive mode." >&2
        exit 1
      fi
    fi
    echo "==> Staging and committing on $branch..."
    run_cmd git add -A
    run_cmd git commit -m "$commit_msg"
  fi

  if [[ "$branch" != "main" ]]; then
    if ! command -v gh >/dev/null 2>&1 || ! gh auth status >/dev/null 2>&1; then
      echo "GitHub CLI ('gh') must be installed and authenticated to open and merge PRs." >&2
      exit 1
    fi

    echo "==> Pushing $branch to origin..."
    run_cmd git push -u origin "$branch"

    pr_number=""
    pr_url=""
    if [[ "$dry_run" == true ]]; then
      echo "[dry-run] gh pr list -R $origin_repo --head $branch --state open --json number,url"
      if [[ -n "$pr_title" ]]; then
        echo "[dry-run] gh pr create -R $origin_repo --base main --head $branch --title $(printf '%q' "$pr_title") --fill"
      else
        echo "[dry-run] gh pr create -R $origin_repo --base main --head $branch --fill"
      fi
      if [[ "$wait_checks" == true ]]; then
        echo "[dry-run] gh pr checks <pr> -R $origin_repo --watch"
      fi
      echo "[dry-run] gh pr merge <pr> -R $origin_repo --merge"
    else
      pr_info="$(gh pr list -R "$origin_repo" --head "$branch" --state open --json number,url --jq '.[0] | "\(.number)\t\(.url)"' 2>/dev/null || true)"
      if [[ -z "$pr_info" ]]; then
        echo "==> Creating Pull Request against main..."
        if [[ -n "$pr_title" ]]; then
          gh pr create -R "$origin_repo" --base main --head "$branch" --title "$pr_title" --fill
        else
          gh pr create -R "$origin_repo" --base main --head "$branch" --fill
        fi
        pr_info="$(gh pr list -R "$origin_repo" --head "$branch" --state open --json number,url --jq '.[0] | "\(.number)\t\(.url)"' 2>/dev/null || true)"
      fi
      pr_number="${pr_info%%$'\t'*}"
      pr_url="${pr_info#*$'\t'}"
      if [[ -z "$pr_number" ]]; then
        echo "Failed to resolve PR number for branch '$branch'." >&2
        exit 1
      fi
      merged_pr_url="$pr_url"

      if [[ "$wait_checks" == true ]]; then
        echo "==> Waiting for PR #$pr_number checks..."
        gh pr checks "$pr_number" -R "$origin_repo" --watch
      fi

      echo "==> Merging PR #$pr_number ($pr_url) into main..."
      gh pr merge "$pr_number" -R "$origin_repo" --merge
    fi

    echo "==> Syncing local main..."
    run_cmd git fetch origin main
    if [[ "$work_root" == "$main_worktree" ]]; then
      run_cmd git checkout main
      run_cmd git pull --ff-only origin main
    else
      main_dirty="$(git -C "$main_worktree" status --porcelain)"
      if [[ -n "$main_dirty" ]]; then
        echo "Primary main worktree at '$main_worktree' has uncommitted changes:" >&2
        git -C "$main_worktree" status -s >&2
        echo "Clean or commit '$main_worktree' before building from main." >&2
        exit 1
      fi
      run_cmd git -C "$main_worktree" pull --ff-only origin main
    fi
    build_root="$main_worktree"
  else
    echo "==> Syncing and pushing main..."
    run_cmd git fetch origin main
    run_cmd git pull --ff-only origin main
    run_cmd git push origin main
    build_root="$work_root"
  fi
fi

echo "==> Building and installing Caipora.app from $build_root..."
if [[ ${#install_args[@]} -gt 0 ]]; then
  run_cmd "$build_root/build.sh" install "${install_args[@]}"
else
  run_cmd "$build_root/build.sh" install
fi

echo ""
echo "==> Done!"
if [[ -n "$merged_pr_url" ]]; then
  echo "  PR merged: $merged_pr_url"
fi
if [[ "$dry_run" == true ]]; then
  echo "  Build root: $build_root (dry-run; no changes were made)"
else
  main_sha="$(git -C "$build_root" rev-parse --short HEAD)"
  echo "  main HEAD: $main_sha ($build_root)"
  echo "  Installed: /Applications/Caipora.app"
fi
