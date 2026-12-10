#!/bin/zsh
set -euo pipefail

project_dir="${0:A:h}"
app_path="$project_dir/dist/Developer/CreatWall.app"
rebuild=false

if (( $# > 1 )); then
  print -u2 -- "用法：$0 [--build | --help]"
  exit 2
fi

case "${1:-}" in
  "") ;;
  --build) rebuild=true ;;
  --help|-h)
    print -- "双击此脚本，或在终端运行 ./start.command，启动 CreatWall。"
    print -- "首次使用会自动构建；./start.command --build 可重新构建最新代码。"
    print -- "重新构建前，请先从应用菜单正常退出 CreatWall。"
    exit 0
    ;;
  *)
    print -u2 -- "未知参数：$1"
    print -u2 -- "用法：$0 [--build | --help]"
    exit 2
    ;;
esac

cd "$project_dir"
# Existing bundles must also be rebuilt when their source or resources change.
if [[ -x "$app_path/Contents/MacOS/CreatWall" && "$rebuild" == false ]]; then
  build_inputs=(Package.swift Package.resolved start.command scripts/*.sh(N)
    Sources/**/*(.N) Resources/**/*(.N)
    ThirdParty/WinMux/Package.swift ThirdParty/WinMux/Sources/**/*(.N))
  for build_input in "${build_inputs[@]}"; do
    if [[ "$build_input" -nt "$app_path/Contents/MacOS/CreatWall" ]]; then
      rebuild=true
      break
    fi
  done
fi
if [[ "$rebuild" == true || ! -x "$app_path/Contents/MacOS/CreatWall" ]]; then
  if /usr/bin/pgrep -x CreatWall >/dev/null; then
    print -u2 -- "请先从应用菜单正常退出 CreatWall，再运行此脚本以构建最新代码。"
    exit 1
  fi
  print -- "正在构建 CreatWall，首次构建可能需要几分钟……"
  build_args=()
  # Reuse the existing project cache when available; fresh checkouts use SwiftPM's default cache.
  if [[ -d "$project_dir/work/window-management/host-build" ]]; then
    build_args=(--scratch-path "$project_dir/work/window-management/host-build")
  fi
  "$project_dir/scripts/package-developer-app.sh" "${build_args[@]}"
fi

/usr/bin/open "$app_path"
print -- "已打开 CreatWall。"
