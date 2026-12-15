#!/usr/bin/env bash
set -euo pipefail
set +x
fail() { printf '%s\n' "$1" >&2; exit 2; }
(( $# >= 1 && $# <= 3 )) || fail 'Usage: upload.sh FILE [protected|public|private] [EXISTING_URL]'
file=$1
[[ -f $file && -r $file ]] || fail 'Expected a readable regular file'
visibility=${2:-}
case "$visibility" in
  protected|public|private|'') ;;
  *) fail 'Invalid visibility' ;;
esac
url=${3:-}
if [[ -n $url ]]; then
  [[ $url =~ ^https://files\.myslop\.app/[a-zA-Z0-9_-]+/[a-zA-Z0-9._%~-]+$ ]] || fail 'Expected the original Myslop file URL'
  [[ ${url##*/} != . && ${url##*/} != .. ]] || fail 'Invalid filename'
else
  name=$(node -p 'encodeURIComponent(process.argv[1])' -- "${file##*/}")
  url="https://files.myslop.app/$name"
fi
if [[ -n $visibility ]]; then url+="?visibility=$visibility"; fi
token=${MYSLOP_FILES_TOKEN:-}
if [[ -z $token ]]; then
  token=$(cat "${XDG_CONFIG_HOME:-$HOME/.config}/myslop-files/token") || fail 'Set up Myslop Files first'
fi
[[ -n $token && $token != *$'\n'* && $token != *$'\r'* ]] || fail 'Invalid Myslop token'
printf 'Authorization: Bearer %s\n' "$token" |
  curl -q --silent --show-error --fail-with-body --globoff --header @- --upload-file "$file" "$url"
