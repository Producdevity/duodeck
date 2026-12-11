#!/bin/bash
# Builds the source release asset that ships next to an image: <outdir>/duodeck-<version>-sources.tar, split into
# .partNN files over SPLIT_MIB (default 1900), and its index SOURCES.md, inside the tar and next to it.
#   tools/release-sources.sh [--db rootfs.tar] [--fex-packages list] [--debian-versions tsv] [--busybox-versions tsv] [--estimate]
#                            <version> <commit> <packages-file> <outdir>
# <packages-file> is `pacman -Q` run in the image; an optional third column is the pkgbase. Without it, --db reads the
# pkgbase from the pacman database in the image's rootfs tar. --fex-packages defaults to
# out/fex-rootfs/fex-mesa.packages.txt. --debian-versions is the image's
# /usr/share/duodeck/duodeck-screenshot.debian.tsv; without it, Debian's current glibc is bundled. --busybox-versions is
# the image's /usr/share/duodeck/update/busybox.debian.tsv, the same for the update installer's busybox.
# Version-control sources are bundled as the tree at the pinned commit, without history. Packages whose PKGBUILD runs
# `cargo fetch` also get the crates, from `cargo vendor --locked`. --estimate resolves every PKGBUILD, fetches and sizes
# those trees, and sizes the other upstream files with HEAD requests. Downloads are cached in cache/sources/.
# Exits 1 when a source is missing. Free space on the cache and output volumes must stay above MIN_FREE_GB (default 20).
set -euo pipefail

ALARM_GIT=https://github.com/archlinuxarm/PKGBUILDs
ARCH_GIT=https://gitlab.archlinux.org/archlinux/packaging/packages
ROCKNIX_GIT=https://github.com/ROCKNIX/distribution
UBOOT_GIT=https://source.denx.de/u-boot/u-boot.git
ALARM=/cache/alarm-pkgbuilds.git
export GIT_TERMINAL_PROMPT=0

# ---- inside the Arch Linux ARM container: resolve PKGBUILDs and run makepkg --allsource

gitlab_path() {
  local p
  p=$(printf %s "$1" | sed -E 's/([a-zA-Z0-9]+)\+([a-zA-Z]+)/\1-\2/g; s/\+/plus/g; s/[^a-zA-Z0-9_.-]/-/g; s/[_-]{2,}/-/g')
  [ "$p" = tree ] && p=unix-tree
  echo "$p"
}

pkgbuild_version() {
  local e v r
  field() { sed -n -E "s/^$1=[\"']?([^\"'[:space:]#]*).*/\1/p" "$2" | head -n1; }
  e=$(field epoch "$1") v=$(field pkgver "$1") r=$(field pkgrel "$1")
  if [[ $e$v$r == *[\$\`\(]* ]]; then
    runuser -u builder -- bash -c 'cd /tmp && source "$1" >/dev/null 2>&1; printf %s "${epoch:+$epoch:}$pkgver-$pkgrel"' _ "$1"
  else
    printf %s "${e:+$e:}$v-$r"
  fi
}

alarm_find() {
  local dirs c d tmp
  dirs=$(awk -F/ -v b="$1" '$2 == b { print $1 "/" $2 }' /state/alarm-paths)
  [ -n "$dirs" ] || return 1
  tmp=$(mktemp) && chmod 644 "$tmp"
  for c in $(git -C "$ALARM" log --format=%H HEAD -- $(sed 's|$|/PKGBUILD|' <<<"$dirs")); do
    for d in $dirs; do
      git -C "$ALARM" show "$c:$d/PKGBUILD" >"$tmp" 2>/dev/null || continue
      if [ "$(pkgbuild_version "$tmp")" = "$2" ]; then rm -f "$tmp"; echo "$c $d"; return 0; fi
    done
  done
  rm -f "$tmp"
  return 1
}

arch_fetch() {
  local repo url tag code commit
  repo=$(gitlab_path "$1") tag=${2//:/-}
  url=$ARCH_GIT/$repo
  # GitLab answers 429 while it rate-limits, 404 for a missing tag and a redirect to its login for a missing repository.
  for _ in $(seq 12); do
    code=$(curl -s -o "$3.tar.gz" -w '%{http_code}' "$url/-/archive/$tag/$repo-$tag.tar.gz") || code=000
    case $code in 200|404|302) break ;; esac
    sleep 60
  done
  case $code in
    200) ;;
    404) echo "$url has no tag $tag" ;;
    302) echo "no repository $url" ;;
    *) echo "$url: HTTP $code" ;;
  esac
  [ "$code" = 200 ] || { rm -f "$3.tar.gz"; return 1; }
  commit=$({ gzip -dc "$3.tar.gz" 2>/dev/null || true; } | git get-tar-commit-id)
  tar -xzf "$3.tar.gz" -C "$3" --strip-components=1
  rm -f "$3.tar.gz"
  echo "[$repo $tag]($url/-/tree/$tag) ($commit)"
}

repo_for() {
  local r
  r=/cache/git/$(printf %s "$1" | sed -E 's|^[a-z+]+://||; s|/+$||; s|\.git$||; s|[^A-Za-z0-9._-]|_|g')
  [ -d "$r" ] || flock /cache/git/.lock sh -c '[ -d "$1" ] || git init -q --bare "$1"' _ "$r"
  echo "$r"
}

git_pin() {
  local r=$1 u=$2 v=${3#*=} ref dst err
  pin_note="" unpinned=0
  case $3 in
    tag=*) ref=refs/tags/$v dst=$ref ;;
    commit=*) ref=$v dst=refs/duodeck/$v ;;
    branch=*) ref=refs/heads/$v dst=$ref pin_note="branch $v: its tip when this archive was made" unpinned=1 ;;
    '') ref=HEAD dst=refs/duodeck/HEAD pin_note="no pin: the default branch when this archive was made" unpinned=1 ;;
    *) return 1 ;;
  esac
  # makepkg checks out any ref a tag= names, a commit id too
  [[ $3 == tag=* && $v =~ ^[0-9a-f]{40}$ ]] && ref=$v dst=refs/duodeck/$v
  if [ "$unpinned" = 0 ] && commit=$(git -C "$r" rev-parse -q --verify "$dst^{commit}"); then return; fi
  local -a g=(git -C "$r" -c pack.threads=2 -c gc.auto=0 -c maintenance.auto=false) full
  err=$(mktemp)
  # Servers do not resolve an abbreviated commit id, and some serve no shallow fetches or only git's dumb HTTP protocol:
  # then the whole history is fetched.
  if [[ $3 == commit=* && $v =~ ^[0-9a-f]{7,39}$ ]] || ! flock "$r.lock" "${g[@]}" fetch -q --depth 1 --no-tags "$u" "+$ref:$dst" 2>"$err"; then
    full=(fetch -q --no-tags)
    [ ! -f "$r/shallow" ] || full+=(--unshallow)
    full+=("$u" "+HEAD:refs/duodeck/HEAD" "+refs/heads/*:refs/duodeck/heads/*" "+refs/tags/*:refs/tags/*")
    if ! flock "$r.lock" "${g[@]}" "${full[@]}" 2>"$err" && ! flock "$r.lock" env GIT_SMART_HTTP=0 "${g[@]}" "${full[@]}" 2>"$err"; then
      echo "$u $ref: $(tail -n1 "$err")" >&2; rm -f "$err"; return 1
    fi
    case $3 in
      branch=*) git -C "$r" update-ref "$dst" "refs/duodeck/heads/$v" ;;
      commit=*|tag=*) [ "$dst" = "$ref" ] || git -C "$r" update-ref "$dst" "$v" ;;
    esac
  fi
  rm -f "$err"
  commit=$(git -C "$r" rev-parse --verify "$dst^{commit}")
  # An id pin names the commit, or the annotated tag object that points to it.
  [[ $ref != "$v" || $commit == "$v"* || $(git -C "$r" rev-parse --verify "$dst") == "$v"* ]]
}

hg_pin() {
  local v=${2#*=}
  pin_note="" unpinned=0
  case $2 in
    tag=*|revision=*) ;;
    branch=*) pin_note="branch $v: its tip when this archive was made" unpinned=1 ;;
    '') v=default pin_note="no pin: the default branch when this archive was made" unpinned=1 ;;
    *) return 1 ;;
  esac
  # hg archive names its top directory after the clone's, and makepkg's checksum covers that name.
  hgrepo=/cache/hg/$(printf %s "$1" | sed -E 's|^[a-z+]+://||; s|/+$||; s|[^A-Za-z0-9._-]|_|g')/$3
  mkdir -p "${hgrepo%/*}"
  if [ "$unpinned" = 1 ] || ! hg -R "$hgrepo" log -r "$v" -T . >/dev/null 2>&1; then
    flock "$hgrepo.lock" sh -c 'if [ -d "$1/.hg" ]; then hg -R "$1" pull -q "$2"; else rm -rf "$1" && hg clone -q -U "$2" "$1"; fi' \
      _ "$hgrepo" "$1" || return 1
  fi
  commit=$(hg -R "$hgrepo" log -r "$v" -T '{node}')
}

# Hosts that cannot be fetched from, and a mirror of the same repository: normalised URL, mirror, why, what the mirror is.
MIRRORS='git.gnu.org.ua/gdbm|https://git.savannah.gnu.org/git/gdbm.git|refuses automated clients|the same project repository on its other official host
git.0pointer.net/clone/libcanberra|https://github.com/Distrotech/libcanberra.git|serves a TLS certificate for other host names only|the GitHub mirror of the project repository at git.0pointer.de'

mirror_for() { # url: sets mirror and mirror_why
  local k w what
  while IFS='|' read -r k mirror w what; do
    [ "$k" = "$(norm_url "$1")" ] || continue
    mirror_why="$1 $w; from $mirror, $what"
    return
  done <<<"$MIRRORS"
  return 1
}

arch_mirror() {
  local d=/cache/archsrc/$1-$2 f
  if [ ! -d "$d/$3" ]; then
    f=$(printf %s "$1-$2.src.tar.gz" | sed 's/:/%3A/g; s/+/%2B/g')
    mkdir -p "$d"
    curl -fsSL --retry 3 "https://sources.archlinux.org/sources/packages/$f" |
      tar -xz -C "$d" --strip-components=1 --wildcards "*/$3/" 2>/dev/null || { rm -rf "$d"; return 1; }
  fi
  echo "$d/$3"
}

git_archive() {
  local t
  t=$(mktemp -d)
  git init -q --bare "$t"
  echo "$1/objects" >"$t/objects/info/alternates"
  [ ! -f "$1/shallow" ] || cp "$1/shallow" "$t/shallow"
  printf '* -export-ignore -export-subst\n' >"$t/info/attributes"
  git -C "$t" archive --format=tar --prefix="$3/" "$2" || { rm -rf "$t"; return 1; }
  rm -rf "$t"
}

norm_url() { printf %s "$1" | tr 'A-Z' 'a-z' | sed -E 's|^[a-z+]+://([^@/]*@)?||; s|/+$||; s|\.git$||'; }

remote_size() {
  curl -sIL --max-time 30 "$1" | tr -d '\r' |
    awk '/^HTTP\// { l = "" } tolower($1) == "content-length:" { l = $2 } END { print l }'
}

# Upstream files a PKGBUILD names that are no longer served as they were: source package, file, kind, where.
# url: the same file at a fixed address; makepkg still checks it against the PKGBUILD's checksum.
# tree: the host no longer serves that archive at all; git archive of the tag it was made from, which the checksum
# cannot confirm.
# rezip: the host now compresses its archives differently; the tar is git archive of the tag, compressed as zlib did
# (pigz in one block), and makepkg's checksum confirms it. Where is <repository>#<tag>|<top directory>.
SUBSTITUTES='unzip-6.0-23|unzip-zipbomb-switch.patch|url|https://src.fedoraproject.org/rpms/unzip/raw/a6d716afe05ebb723d223e397945aaa437f045bc/f/unzip-zipbomb-switch.patch
libnewt-0.52.25-2|newt-r0-52-25.tar.gz|tree|https://pagure.io/newt.git#tag=r0-52-25
fcft-3.3.3-1|fcft-3.3.3.tar.gz|rezip|https://codeberg.org/dnkl/fcft.git#tag=3.3.3|fcft'

cargo_vendor() { # destdir: runs prepare(), whose cargo fetch settles each Cargo.lock, then vendors every one; uses job's locals
  local dst=$1 sd=/cache/cargo-src/$part/$key lock d f n
  : >"$work/.cargo"
  mkdir -p "$sd" && chown builder "$sd"
  rm -rf "$work/src"
  (cd "$work" && runuser -u builder -- env SRCDEST="$sd" CARGO_HOME=/cache/cargo \
    makepkg -o -f --holdver --ignorearch --skippgpcheck --nodeps --noconfirm --nocolor) >>"$log" 2>&1 || return 1
  while read -r lock; do
    d=${lock%/Cargo.lock} f=$base-${d//\//_}-cargo-vendor.tar
    (cd "$work/src/$d" && runuser -u builder -- env CARGO_HOME=/cache/cargo \
      cargo vendor --locked --versioned-dirs cargo-vendor >cargo-vendor.toml) 2>>"$log" || return 1
    n=$(find "$work/src/$d/cargo-vendor" -mindepth 1 -maxdepth 1 -type d | wc -l)
    tar --sort=name --owner=0 --group=0 --numeric-owner -cf "$dst/$f" -C "$work/src" "$d/cargo-vendor" "$d/cargo-vendor.toml" ||
      return 1
    printf '%s\t%s\t%s\n' "$d/Cargo.lock" "$f" "$n" >>"$work/.cargo"
  done < <(cd "$work/src" && find . -mindepth 2 -maxdepth 2 -name Cargo.lock | sed 's|^\./||' | sort)
  [ -s "$work/.cargo" ] || { echo "no Cargo.lock after prepare()" >>"$log"; return 1; }
}

job() {
  local part=$1 base=$2 ver=$3 names=$4 key out work origin="" note="" found c d log
  local i j k s p u f r sha path sm smurl why top n bytes=0 unsized="" nunsized=0 len depth label pre
  local commit pin_note unpinned hgrepo b1 b2 mirror mirror_why
  local -a lines=() protos=() vnames=() urls=() repos=() commits=() notes=() flags=() hgrepos=() q=() extra=()
  key=$base-$ver out=/cache/srcpkg/$1/$base-$ver.src.tar.gz work=/cache/work/$1/$base-$ver
  local vcs=/state/vcs/$part/$key dl=/cache/dl/$part/$key cargo=/state/cargo/$part/$key usescargo=0
  result() {
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$part" "$base" "$ver" "$names" "$2" "$3" "$4" >"/state/results/$part/$key"
    echo "[$part] $key: $1${3:+ ($3)}"
  }
  fail() { result failed "$origin" "$1" 0; }
  grep -qs 'cargo fetch' "$work/PKGBUILD" && usescargo=1
  if [ "$ESTIMATE" = 0 ] && [ -f "$out" ] && [ -f "$out.origin" ] && [ -f "$out.vcs" ] &&
      { [ "$usescargo" = 0 ] || [ -f "$out.cargo" ]; }; then
    cp "$out.vcs" "$vcs"
    [ "$usescargo" = 0 ] || cp "$out.cargo" "$cargo"
    result ok "$(sed -n 1p "$out.origin")" "$(sed -n 2p "$out.origin")" "$(stat -c %s "$out")"
    return
  fi
  if [ ! -f "$work/.origin" ]; then
    rm -rf "$work" && mkdir -p "$work"
    if [ "$part" = arch ] && found=$(alarm_find "$base" "$ver"); then
      read -r c d <<<"$found"
      git -C "$ALARM" archive "$c" "$d" | tar -x -C "$work" --strip-components=2
      origin="[archlinuxarm $d]($ALARM_GIT/tree/$c/$d) ($c)"
    else
      if [ "$part" = arch ] && git -C "$ALARM" cat-file -e "HEAD:$(awk -F/ -v b="$base" '$2 == b { print $1 "/" $2; exit }' /state/alarm-paths)/PKGBUILD" 2>/dev/null; then
        note="Arch Linux ARM overrides $base but has no PKGBUILD at $ver; Arch's used"
      fi
      if ! origin=$(arch_fetch "$base" "$ver" "$work"); then
        result missing "" "$origin" 0
        rm -rf "$work"
        return
      fi
    fi
    printf '%s\n%s\n' "$origin" "$note" >"$work/.origin"
  fi
  origin=$(sed -n 1p "$work/.origin") note=$(sed -n 2p "$work/.origin")
  rm -rf "$work/.pkg" "$work/.out" "$work/.vcs" "$work/.cargo" "$work/src"
  mkdir -p "$work/.out" "$work/.vcs"
  grep -qs 'cargo fetch' "$work/PKGBUILD" && usescargo=1
  chown -R builder "$work"
  log=/state/results/$part/$key.log
  mapfile -t lines < <(cd "$work" && runuser -u builder -- makepkg --printsrcinfo 2>>"$log" |
    sed -n -E 's/^\tsource(_[^ ]+)? = //p' | awk '!seen[$0]++')
  [ ${#lines[@]} -gt 0 ] || [ -f "$work/PKGBUILD" ] || { fail "no PKGBUILD"; return; }

  for i in "${!lines[@]}"; do
    s=${lines[i]} p=$(get_protocol "${lines[i]}")
    protos[i]=$p
    case $p in
      git|hg) ;;
      bzr|fossil|svn) fail "$s: $p sources are not supported"; return ;;
      *) continue ;;
    esac
    vnames[i]=$(get_filename "$s")
    u=$(get_url "$s") f=
    [[ $u != *#* ]] || { f=${u#*#} f=${f%%\?*}; }
    u=${u#"$p"+} u=${u%%#*} u=${u%%\?*}
    urls[i]=$u
    if [ "$p" = hg ]; then
      hg_pin "$u" "$f" "${vnames[i]}" || { fail "cannot fetch $s"; return; }
      commits[i]=$commit notes[i]=$pin_note flags[i]=$unpinned hgrepos[i]=$hgrepo
      continue
    fi
    repos[i]=$(repo_for "$u")
    [ -n "$f" ] || continue
    if ! git_pin "${repos[i]}" "$u" "$f"; then
      if mirror_for "$u" && git_pin "${repos[i]}" "$mirror" "$f"; then
        pin_note=$mirror_why
      else
        r=$(arch_mirror "$base" "$ver" "${vnames[i]}") && git_pin "${repos[i]}" "file://$r" "$f" ||
          { fail "cannot fetch $s"; return; }
        pin_note="$u could not be fetched; from the git mirror in Arch's source package at https://sources.archlinux.org/sources/packages/"
      fi
    fi
    commits[i]=$commit notes[i]=$pin_note flags[i]=$unpinned
    q+=("${repos[i]}|$commit|${vnames[i]}|${vnames[i]}|$u|0")
  done

  walk() {
    while [ ${#q[@]} -gt 0 ]; do
      IFS='|' read -r r c pre label u depth <<<"${q[0]}"
      q=("${q[@]:1}")
      [ "$depth" -lt 4 ] && git -C "$r" cat-file -e "$c:.gitmodules" 2>/dev/null || continue
      git -C "$r" show "$c:.gitmodules" >"$work/.vcs/gitmodules"
      while read -r _ _ sha path; do
        sm=$(git config -f "$work/.vcs/gitmodules" --get-regexp '^submodule\..*\.path$' |
          awk -v p="$path" '$2 == p { sub(/^submodule\./, "", $1); sub(/\.path$/, "", $1); print $1; exit }')
        smurl=$(git config -f "$work/.vcs/gitmodules" "submodule.$sm.url" 2>/dev/null) ||
          { echo "$label: no .gitmodules entry for $path" >&2; return 1; }
        if [[ $smurl == ./* || $smurl == ../* ]]; then
          k=${u%/}
          while [[ $smurl == ../* ]]; do smurl=${smurl#../} k=${k%/*}; done
          smurl=$k/${smurl#./}
        fi
        j=-1
        for k in "${!urls[@]}"; do
          [ "${protos[k]}" = git ] && [ "$(norm_url "${urls[k]}")" = "$(norm_url "$smurl")" ] && { j=$k; break; }
        done
        if [ "$j" -lt 0 ]; then # the same repository under another host name: one source with that name
          b1=$(norm_url "$smurl") b1=${b1##*/}
          for k in "${!urls[@]}"; do
            b2=$(norm_url "${urls[k]}")
            [ "${protos[k]}" = git ] && [ "${b2##*/}" = "$b1" ] && { [ "$j" -lt 0 ] && j=$k || { j=-1; break; }; }
          done
        fi
        if [ "$j" -ge 0 ] && [ -z "${commits[j]:-}" ]; then
          git_pin "${repos[j]}" "${urls[j]}" "commit=$sha" || return 1
          commits[j]=$sha notes[j]="no pin; the commit $label records for its submodule $path${pin_note:+; $pin_note}" flags[j]=0
          q+=("${repos[j]}|$sha|${vnames[j]}|${vnames[j]}|${urls[j]}|$((depth + 1))")
        elif [ "$j" -lt 0 ] || [ "${commits[j]}" != "$sha" ]; then
          if [ "$j" -ge 0 ]; then
            r=${repos[j]} why="the commit $label records; the PKGBUILD's source is at ${commits[j]:0:12}"
          else
            r=$(repo_for "$smurl") why="not among the PKGBUILD's sources; the URL and commit $label records"
          fi
          git_pin "$r" "$smurl" "commit=$sha" || return 1
          f="${pre//\//_}_${path//\//_}-${sha:0:12}.tar"
          [[ " ${extra[*]} " == *"|$f|"* ]] ||
            extra+=("$r|$sha|$pre/$path|$f|submodule $path of $label: $smurl|$why${pin_note:+; $pin_note}")
          q+=("$r|$sha|$pre/$path|$label/$path|$smurl|$((depth + 1))")
        fi
      done < <(git -C "$r" ls-tree -r "$c" | awk '$1 == "160000"')
    done
  }
  walk || { fail "cannot resolve the submodules"; return; }
  for i in "${!repos[@]}"; do
    [ -z "${commits[i]:-}" ] || continue
    git_pin "${repos[i]}" "${urls[i]}" "" || { fail "cannot fetch ${lines[i]}"; return; }
    commits[i]=$commit notes[i]=$pin_note flags[i]=$unpinned
    q+=("${repos[i]}|$commit|${vnames[i]}|${vnames[i]}|${urls[i]}|0")
  done
  walk || { fail "cannot resolve the submodules"; return; }

  : >"$work/.vcs/records"
  vcs_tar() {
    if [[ $1 == x* ]]; then
      IFS='|' read -r r sha pre _ <<<"${extra[${1#x}]}"
      git_archive "$r" "$sha" "$pre"
    elif [ -n "${hgrepos[$1]:-}" ]; then
      hg -R "${hgrepos[$1]}" archive --config ui.archivemeta=false -r "${commits[$1]}" -t tar -p "${vnames[$1]}" -
    else
      git_archive "${repos[$1]}" "${commits[$1]}" "${vnames[$1]}"
    fi
  }
  local -a vitems=()
  for i in "${!commits[@]}"; do
    vitems+=("$i")
    printf '%s\t%s\t%s\t%s\t%s\n' "${lines[i]}" "${vnames[i]}-${commits[i]:0:12}.tar" "${commits[i]}" \
      "${notes[i]:-}" "${flags[i]:-0}" >>"$work/.vcs/records"
  done
  for i in "${!extra[@]}"; do
    vitems+=("x$i")
    IFS='|' read -r _ sha _ f s why <<<"${extra[i]}"
    printf '%s\t%s\t%s\t%s\t0\n' "$s" "$f" "$sha" "$why" >>"$work/.vcs/records"
  done
  cp "$work/.vcs/records" "$vcs"

  if [ "$ESTIMATE" = 1 ]; then
    for i in "${vitems[@]}"; do
      n=$(vcs_tar "$i" | gzip -c | wc -c) || { fail "cannot archive VCS source $i"; return; }
      bytes=$((bytes + n))
    done
    for i in "${!lines[@]}"; do
      case ${protos[i]} in
        git|hg) ;;
        local) s=$(get_filename "${lines[i]}"); [ ! -f "$work/$s" ] || bytes=$((bytes + $(stat -c %s "$work/$s"))) ;;
        *) len=$(remote_size "$(get_url "${lines[i]}")")
          if [ -n "$len" ] && [ "$len" -gt 0 ]; then bytes=$((bytes + len)); else nunsized=$((nunsized + 1)) unsized+=" ${lines[i]}"; fi ;;
      esac
    done
    if [ "$usescargo" = 1 ]; then
      mkdir -p "$work/.cv"
      cargo_vendor "$work/.cv" || { fail "cargo vendor failed; see the log"; return; }
      for f in "$work"/.cv/*.tar; do bytes=$((bytes + $(gzip -c "$f" | wc -c))); done
      cp "$work/.cargo" "$cargo"
      rm -rf "$work/.cv" "$work/src"
    fi
    result estimate "$origin" "$nunsized$unsized" "$bytes"
    return
  fi

  mkdir -p "$dl"
  for i in "${!vnames[@]}"; do
    rm -rf "${dl:?}/${vnames[i]}"
    if [ "${protos[i]}" = git ]; then ln -sfn "${repos[i]}" "$dl/${vnames[i]}"; else ln -sfn "${hgrepos[i]}" "$dl/${vnames[i]}"; fi
  done
  local -a skipsums=()
  local sk sf skind swhere
  while IFS='|' read -r sk sf skind swhere; do
    [ "$sk" = "$key" ] || continue
    case $skind in
      url)
        curl -fsSL --retry 3 -o "$dl/$sf" "$swhere" || { fail "cannot fetch $swhere"; return; }
        note+="${note:+; }$sf from $swhere, the commit whose file matches the PKGBUILD's checksum" ;;
      tree)
        r=$(repo_for "${swhere%%#*}")
        git_pin "$r" "${swhere%%#*}" "${swhere#*#}" || { fail "cannot fetch $swhere"; return; }
        git_archive "$r" "$commit" "${sf%.tar.gz}" | gzip -n >"$dl/$sf"
        skipsums=(--skipchecksums)
        note+="${note:+; }$sf: its host no longer serves it; git archive of tag ${swhere##*=} (commit $commit) from ${swhere%%#*}, which the PKGBUILD's checksum cannot confirm" ;;
      rezip)
        sm=${swhere%|*}
        r=$(repo_for "${sm%%#*}")
        git_pin "$r" "${sm%%#*}" "${sm#*#}" || { fail "cannot fetch $sm"; return; }
        git -C "$r" archive --format=tar --prefix="${swhere##*|}/" "$commit" | pigz -n -6 -b 524288 >"$dl/$sf" ||
          { fail "cannot archive $sm"; return; }
        note+="${note:+; }$sf: its host now compresses the archive differently; the same tar from tag ${sm##*=} (commit $commit) of ${sm%%#*}, compressed as before, which matches the PKGBUILD's checksum" ;;
    esac
  done <<<"$SUBSTITUTES"
  chown -R builder "$dl"
  if ! (cd "$work" && runuser -u builder -- env SRCDEST="$dl" SRCPKGDEST="$work/.out" \
      makepkg --source -f --holdver --ignorearch --skippgpcheck "${skipsums[@]}" --nodeps --noconfirm --nocolor) >>"$log" 2>&1; then
    fail "makepkg: $(grep -E 'ERROR|FAILED|error:' "$log" | tail -n 2 | tr '\n\t|' '   ')"
    return
  fi
  mkdir "$work/.pkg"
  tar -xzf "$work"/.out/*.src.tar.gz -C "$work/.pkg"
  top=$(cd "$work/.pkg" && echo *)
  for i in "${!lines[@]}"; do
    case ${protos[i]} in git|hg|local) continue ;; esac
    s=$(get_filename "${lines[i]}")
    [ -e "$work/.pkg/$top/$s" ] && continue
    if [ -e "$work/$s" ]; then cp "$work/$s" "$work/.pkg/$top/"; else cp "$dl/$s" "$work/.pkg/$top/"; fi
  done
  for i in "${vitems[@]}"; do
    if [[ $i == x* ]]; then IFS='|' read -r _ _ _ f _ <<<"${extra[${i#x}]}"; else f=${vnames[i]}-${commits[i]:0:12}.tar; fi
    vcs_tar "$i" >"$work/.pkg/$top/$f" || { fail "cannot archive $f"; return; }
  done
  if [ "$usescargo" = 1 ]; then
    cargo_vendor "$work/.pkg/$top" || { fail "cargo vendor failed; see the log"; return; }
    cp "$work/.cargo" "$cargo"
  fi
  tar --sort=name --owner=0 --group=0 --numeric-owner -czf "$out.part" -C "$work/.pkg" "$top"
  mv "$out.part" "$out"
  printf '%s\n%s\n' "$origin" "$note" >"$out.origin"
  cp "$work/.vcs/records" "$out.vcs"
  if [ "$usescargo" = 1 ]; then cp "$work/.cargo" "$out.cargo"; else rm -f "$out.cargo"; fi
  rm -rf "$work/.pkg" "$work/.out" "$work/.vcs" "$work/.cargo" "$work/src" "$dl"
  result ok "$origin" "$note" "$(stat -c %s "$out")"
}

container_main() {
  local f n v b ver pk
  declare -A own=() dbver=() dbbase=() dbpackager=() group=()
  pacman-key --init >/dev/null 2>&1 && pacman-key --populate archlinuxarm >/dev/null 2>&1
  pacman -Sy --noconfirm --needed --disable-sandbox git fakeroot mercurial openssl openssl-3 pigz rust debugedit >/dev/null
  useradd -m builder
  git config --system safe.directory '*'
  # The bind-mounted cache reports changing inode numbers, which makes `git apply -3` in a PKGBUILD's prepare() fail.
  git config --system core.checkStat minimal
  [ -d "$ALARM" ] || git clone -q --bare "$ALARM_GIT" "$ALARM"
  git -C "$ALARM" fetch -q origin '+refs/heads/*:refs/heads/*'
  git -C "$ALARM" log --format= --name-only HEAD | grep -E '^[^/]+/[^/]+/PKGBUILD$' | sort -u >/state/alarm-paths
  mkdir -p /cache/git /cache/work/{arch,fex} /cache/dl/{arch,fex} /cache/srcpkg/{arch,fex} /state/{results,vcs,cargo}/{arch,fex} \
    /cache/cargo /cache/cargo-src
  chown builder /cache/cargo /cache/cargo-src

  mkdir -p /tmp/own /state/own && tar -xzf /state/own.tar.gz -C /tmp/own && chown -R builder /tmp/own
  for f in /tmp/own/packages/*/PKGBUILD; do
    n=$(basename "$(dirname "$f")")
    (cd "$(dirname "$f")" && runuser -u builder -- makepkg --printsrcinfo) >"/state/own/$n.srcinfo" ||
      echo "packages/$n: makepkg --printsrcinfo failed" >&2
    v=$(awk -F' = ' '$1 == "\tepoch" { e = $2 ":" } $1 == "\tpkgver" { v = $2 } $1 == "\tpkgrel" { r = $2 }
      END { print e v "-" r }' "/state/own/$n.srcinfo")
    while read -r pk; do own[$pk]=$v; done < <(sed -n 's/^pkgname = //p' "/state/own/$n.srcinfo")
  done

  if [ -f /db.tar ]; then
    mkdir -p /tmp/db && tar -xf /db.tar -C /tmp/db --wildcards '*var/lib/pacman/local/*/desc'
    while IFS=$'\t' read -r n v b pk; do dbver[$n]=$v dbbase[$n]=$b dbpackager[$n]=$pk; done < <(
      find /tmp/db -path '*/var/lib/pacman/local/*/desc' -exec awk '/^%NAME%$/ { getline; n = $0 }
        /^%VERSION%$/ { getline; v = $0 } /^%BASE%$/ { getline; b = $0 } /^%PACKAGER%$/ { getline; p = $0 }
        END { print n "\t" v "\t" (b ? b : n) "\t" p }' {} \;)
  fi

  : >/state/own-installed
  missing() { printf 'missing\tarch\t%s\t%s\t%s\t\t%s\t0\n' "$1" "$2" "$1" "$3" >"/state/results/arch/$1-$2"; }
  while read -r n v b _; do
    [[ -z $n || $n == \#* ]] && continue
    if [ "${own[$n]:-}" = "$v" ]; then echo "$n $v" >>/state/own-installed; continue; fi
    if [ -z "${b:-}" ]; then
      if [ -z "${dbver[$n]:-}" ]; then missing "$n" "$v" "no pkgbase column, and not in a --db pacman database"; continue; fi
      if [ "${dbver[$n]}" != "$v" ]; then missing "$n" "$v" "no pkgbase: the --db pacman database has ${dbver[$n]}"; continue; fi
      b=${dbbase[$n]}
    fi
    if [ "${dbpackager[$n]:-}" = "Unknown Packager" ]; then
      missing "$n" "$v" "built locally, but no packages/*/PKGBUILD at this commit has this version"
      continue
    fi
    group["arch $b $v"]+="$n,"
  done </state/packages
  while read -r n v b _; do
    [[ -z $n || $n == \#* ]] && continue
    group["fex $b $v"]+="$n,"
  done </state/fex.list
  for f in "${!group[@]}"; do echo "$f ${group[$f]%,}"; done | sort >/state/jobs
  echo "$(wc -l </state/jobs) source packages to resolve"
  xargs -P "${JOBS:-4}" -L 1 bash /src/tools/release-sources.sh --job </state/jobs || true
}

case ${1:-} in
  --container) shift; ESTIMATE=$1; export ESTIMATE; container_main; exit ;;
  --job) shift; set +u; . /usr/share/makepkg/util/source.sh; set -u; job "$@"; exit ;;
esac

# ---- on the host

usage() { sed -n '2,12p' "$0" >&2; exit 2; }
abspath() { (cd "$(dirname "$1")" && printf '%s/%s\n' "$(pwd)" "$(basename "$1")"); }
step() { echo "== $(date +%H:%M:%S) $*"; }
gb() { awk -v k="$1" 'BEGIN { printf "%.1f", k / 1048576 }'; }
avail_kb() { df -k "$ROOT/cache" "$outdir" | awk 'NR > 1 && (m == "" || $4 < m) { m = $4 } END { print m }'; }
space_ok() {
  local free
  free=$(avail_kb)
  if [ $((free - ${1:-0})) -lt $((MIN_FREE_GB * 1048576)) ]; then
    echo "stopping: $(gb "$free") GB free${1:+, $(gb "$1") GB still needed}; free space must stay above $MIN_FREE_GB GB." \
      "This run has used $(gb $((start_free - free))) GB." >&2
    return 1
  fi
}
fetch() {
  [ -f "$3" ] || { curl -fsSL --retry 3 -C - -o "$3.part" "$1" && mv "$3.part" "$3"; }
  echo "$2  $3" | shasum -a 256 -c - >/dev/null || { echo "$3: sha256 mismatch" >&2; exit 1; }
}
link() { mkdir -p "$(dirname "$2")" && ln -f "$1" "$2"; }

estimate=0 db="" fexlist="" debvers="" bbvers=""
while [ $# -gt 0 ]; do
  case $1 in
    --db) db=$(abspath "$2"); shift 2 ;;
    --fex-packages) fexlist=$(abspath "$2"); shift 2 ;;
    --debian-versions) debvers=$(abspath "$2"); shift 2 ;;
    --busybox-versions) bbvers=$(abspath "$2"); shift 2 ;;
    --estimate) estimate=1; shift ;;
    -*) usage ;;
    *) break ;;
  esac
done
[ $# = 4 ] || usage
version=$1 pkgfile=$(abspath "$3") outdir=$4
mkdir -p "$outdir" && outdir=$(cd "$outdir" && pwd)
cd "$(dirname "$0")/.."
ROOT=$PWD
commit=$(git rev-parse --verify "$2^{commit}")
short=${commit:0:12}
fexlist=${fexlist:-$ROOT/out/fex-rootfs/fex-mesa.packages.txt}
DEVICE_NAME=${DEVICE_NAME:-anbernic-rg-ds}
SPLIT_MIB=${SPLIT_MIB:-1900} MIN_FREE_GB=${MIN_FREE_GB:-20}
cache=$ROOT/cache/sources state=$ROOT/cache/sources/runs/$version stage=$ROOT/cache/sources/runs/$version/stage
name=duodeck-$version-sources.tar
mkdir -p "$cache" "$state"
conf=$state/device.conf
git show "$commit:devices/$DEVICE_NAME/device.conf" >"$conf"
. "$conf"

start_free=$(avail_kb)
echo "free: $(gb "$start_free") GB (minimum $MIN_FREE_GB GB); $(sysctl -n vm.swapusage)"
space_ok || exit 3

tarball=cache/alarm.tar.gz
[ -f "$tarball" ] || { echo "run tools/fetch.sh first"; exit 1; }
base=duodeck-alarm:$(shasum -a 256 "$tarball" | cut -c1-12)
docker image inspect "$base" >/dev/null 2>&1 || docker import --platform linux/arm64 "$tarball" "$base"

if [ "$estimate" = 0 ]; then
  rm -rf "$stage" && mkdir -p "$stage"
  step "duodeck at $short"
  f=$cache/duodeck-$commit.tar.gz
  [ -f "$f" ] || { git archive --format=tar.gz --prefix="duodeck-$short/" -o "$f.part" "$commit" && mv "$f.part" "$f"; }
  link "$f" "$stage/duodeck/duodeck-$short.tar.gz"

  step "linux $KERNEL_VERSION and ROCKNIX at $ROCKNIX_COMMIT"
  kurl=https://cdn.kernel.org/pub/linux/kernel/v${KERNEL_VERSION%%.*}.x/linux-$KERNEL_VERSION.tar.xz
  fetch "$kurl" "$KERNEL_SHA256" "$cache/linux-$KERNEL_VERSION.tar.xz"
  link "$cache/linux-$KERNEL_VERSION.tar.xz" "$stage/linux/linux-$KERNEL_VERSION.tar.xz"
  rk=$cache/rocknix rshort=${ROCKNIX_COMMIT:0:12} rkp=projects/ROCKNIX
  kernel_paths="$rkp/packages/linux/patches $rkp/devices/$ROCKNIX_SOC $rkp/packages/linux-drivers/generic-dsi"
  uboot_pkg=$rkp/devices/$ROCKNIX_SOC/packages/u-boot-Specific
  uboot_paths="$uboot_pkg $rkp/devices/$ROCKNIX_SOC/packages/u-boot $rkp/devices/$ROCKNIX_SOC/options
    $rkp/devices/$ROCKNIX_SOC/bootloader $rkp/bootloader $rkp/packages/tools/rkbin/package.mk packages/tools/rkbin/package.mk"
  [ -d "$rk/.git" ] || git clone -q --filter=blob:none --no-checkout "$ROCKNIX_GIT" "$rk"
  git -C "$rk" cat-file -e "$ROCKNIX_COMMIT^{commit}" 2>/dev/null || git -C "$rk" fetch -q origin "$ROCKNIX_COMMIT"
  # shellcheck disable=SC2086
  git -C "$rk" sparse-checkout set --no-cone $(printf '/%s\n' $kernel_paths $uboot_paths)
  git -C "$rk" checkout -qf "$ROCKNIX_COMMIT"
  for part in linux u-boot; do
    f=$cache/rocknix-$rshort-$part.tar.gz
    [ "$part" = linux ] && paths=$kernel_paths || paths=$uboot_paths
    # shellcheck disable=SC2086
    [ -f "$f" ] || git -C "$rk" archive --format=tar.gz --prefix="rocknix-$rshort/" -o "$f" "$ROCKNIX_COMMIT" -- $paths
    link "$f" "$stage/$part/rocknix-$rshort-$part.tar.gz"
  done

  step "U-Boot as ROCKNIX's u-boot-Specific builds it"
  mk=$rk/$uboot_pkg/package.mk
  uver=$(sed -n 's/^PKG_VERSION="\(.*\)"/\1/p' "$mk") usha=$(sed -n 's/^PKG_SHA256="\(.*\)"/\1/p' "$mk")
  grep -qxF 'PKG_URL="https://github.com/u-boot/u-boot/archive/${PKG_VERSION}.tar.gz"' "$mk" ||
    { echo "$uboot_pkg/package.mk takes U-Boot from somewhere new; update this script" >&2; exit 1; }
  uurl=https://github.com/u-boot/u-boot/archive/$uver.tar.gz
  fetch "$uurl" "$usha" "$cache/u-boot-$uver.tar.gz"
  ucommit=$(git ls-remote "$UBOOT_GIT" "refs/tags/$uver*" 2>/dev/null | awk -v t="refs/tags/$uver^{}" '$2 == t { print $1 }')
  [ -n "$ucommit" ] || { echo "cannot read tag $uver from $UBOOT_GIT" >&2; exit 1; }
  [ "$({ gzip -dc "$cache/u-boot-$uver.tar.gz" 2>/dev/null || true; } | git get-tar-commit-id)" = "$ucommit" ] ||
    { echo "u-boot-$uver.tar.gz is not U-Boot's $uver ($ucommit)" >&2; exit 1; }
  link "$cache/u-boot-$uver.tar.gz" "$stage/u-boot/u-boot-$uver.tar.gz"
  bl31=$(sed -n 's|.*PKG_BL31=.*/\([^/"]*\)"$|\1|p' "$mk") ddr=$(sed -n 's|.*PKG_DDR_BIN=.*/\([^/"]*\)"$|\1|p' "$mk")
  rkbin=$(sed -n 's/.*PKG_VERSION="\([0-9a-f]\{40\}\)".*/\1/p' "$rk/$rkp/packages/tools/rkbin/package.mk" | tail -n1)
fi

step "Debian's glibc, linked statically into duodeck-screenshot"
mkdir -p "$cache/debian"
pinned=0
if [ -n "$debvers" ]; then cp "$debvers" "$cache/debian/versions.tsv" && pinned=1; fi
docker run --rm --platform linux/arm64 --memory 2g -e ESTIMATE="$estimate" -e PINNED="$pinned" -v "$cache/debian:/out" \
  debian:trixie-slim bash -euo pipefail -c '
  sed -i "s/^Types: deb\$/Types: deb deb-src/" /etc/apt/sources.list.d/debian.sources
  apt-get update -qq
  if [ "$PINNED" = 0 ]; then
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends gcc libc6-dev linux-libc-dev >/dev/null
    dpkg-query -W -f "\${Package}\t\${Version}\t\${source:Package}\t\${source:Version}\n" \
      libc6-dev $(dpkg-query -W -f "\${Package}\n" "libgcc-*-dev") linux-libc-dev >/out/versions.tsv
  fi
  read -r _ _ src ver </out/versions.tsv
  apt-cache showsrc "$src" | grep -x "Version: $ver" >/dev/null ||
    { echo "Debian no longer has $src $ver; build the image again so it links the current one" >&2; exit 1; }
  if [ "$ESTIMATE" = 1 ]; then
    apt-get source -qq --print-uris "$src=$ver" >/out/uris
  else
    mkdir -p "/out/$src-$ver" && cd "/out/$src-$ver" && apt-get source -qq --download-only "$src=$ver" >/dev/null
  fi'
read -r _ _ dsrc dver <"$cache/debian/versions.tsv"
tools_so=$(git show "$commit:rootfs/Dockerfile" | sed -n 's|^COPY --from=tools /\([^ ]*\.so\) \(/[^ ]*\)$|`\2\1`|p' |
  sed 's|//|/|' | paste -sd, - | sed 's/,/, /g')
deb_row() { awk -F'\t' -v p="$1" '$1 ~ p && $2 != "" { print $1 " " $2 " (Debian source " $3 " " $4 ")" }' "$cache/debian/versions.tsv"; }
if [ "$estimate" = 0 ]; then
  ls "$cache/debian/$dsrc-$dver/"*.dsc >/dev/null
  for f in "$cache/debian/$dsrc-$dver"/*; do link "$f" "$stage/debian/$(basename "$f")"; done
fi

step "Debian's busybox, in the update installer"
mkdir -p "$cache/busybox"
bbpinned=0
if [ -n "$bbvers" ]; then cp "$bbvers" "$cache/busybox/versions.tsv" && bbpinned=1; fi
docker run --rm --platform linux/arm64 --memory 2g -e ESTIMATE="$estimate" -e PINNED="$bbpinned" -v "$cache/busybox:/out" \
  debian:trixie-slim bash -euo pipefail -c '
  sed -i "s/^Types: deb\$/Types: deb deb-src/" /etc/apt/sources.list.d/debian.sources
  apt-get update -qq
  if [ "$PINNED" = 0 ]; then
    v=$(apt-cache policy busybox-static | sed -n "s/^ *Candidate: //p")
    s=$(apt-cache show "busybox-static=$v" | sed -n "s/^Source: \([^ ]*\).*/\1/p" | head -n1)
    printf "busybox-static\t%s\t%s\t%s\n" "$v" "${s:-busybox}" "$v" >/out/versions.tsv
  fi
  read -r _ _ src ver </out/versions.tsv
  apt-cache showsrc "$src" | grep -x "Version: $ver" >/dev/null ||
    { echo "Debian no longer has $src $ver; build the image again so it carries the current one" >&2; exit 1; }
  if [ "$ESTIMATE" = 1 ]; then
    apt-get source -qq --print-uris "$src=$ver" >/out/uris
  else
    mkdir -p "/out/$src" && cd "/out/$src" && rm -f ./* && apt-get source -qq --download-only "$src=$ver" >/dev/null
  fi'
read -r bpkg bbin bsrc bver <"$cache/busybox/versions.tsv"
if [ "$estimate" = 0 ]; then
  ls "$cache/busybox/$bsrc/"*.dsc >/dev/null
  for f in "$cache/busybox/$bsrc"/*; do link "$f" "$stage/debian/$(basename "$f")"; done
fi

step "Arch Linux ARM and FEX x86 packages ($([ "$estimate" = 1 ] && echo estimate || echo source packages))"
cp "$pkgfile" "$state/packages"
grep -v '^#' "$fexlist" >"$state/fex.list" || true
git archive --format=tar.gz -o "$state/own.tar.gz" "$commit" packages
rm -rf "$state/results" "$state/own" "$state/vcs" "$state/cargo"
cname=duodeck-sources-$$
trap 'docker stop "$cname" >/dev/null 2>&1 || true' INT TERM
docker run --rm --name "$cname" --platform linux/arm64 --memory 2g -e JOBS -v "$ROOT:/src:ro" -v "$cache:/cache" -v "$cache/pacman-pkg:/var/cache/pacman/pkg" \
  -v "$state:/state" ${db:+-v "$db:/db.tar:ro"} "$base" bash /src/tools/release-sources.sh --container "$estimate" &
pid=$!
while kill -0 "$pid" 2>/dev/null; do
  space_ok || { docker stop "$cname" >/dev/null; wait "$pid" || true; exit 3; }
  sleep 10
done
wait "$pid"

results() { find "$state/results" -type f ! -name '*.log' -exec cat {} +; }
cargo_records() {
  find "$state/cargo" -type f | sort | while read -r f; do
    awk -F'\t' -v OFS='\t' -v p="$(basename "$(dirname "$f")")" -v b="$(basename "$f")" '{ print p, b, $0 }' "$f"
  done
}
vcs_records() {
  find "$state/vcs" -type f | sort | while read -r f; do
    awk -F'\t' -v OFS='\t' -v p="$(basename "$(dirname "$f")")" -v b="$(basename "$f")" '{ print p, b, $0 }' "$f"
  done
}
while read -r part b v names; do
  [ -f "$state/results/$part/$b-$v" ] ||
    printf 'failed\t%s\t%s\t%s\t%s\t\tjob did not finish\t0\n' "$part" "$b" "$v" "$names" >"$state/results/$part/$b-$v"
done <"$state/jobs"
results | sort -t$'\t' -k2,2 -k3,3 >"$state/results.tsv"
nmissing=$(awk -F'\t' '$1 == "missing" || $1 == "failed"' "$state/results.tsv" | wc -l | tr -d ' ')

if [ "$estimate" = 1 ]; then
  awk -F'\t' '$1 == "estimate" { s[$2] += $8; split($7, u, " "); n[$2] += u[1]; c[$2]++ }
    END { for (p in s) printf "%s: %d source packages, %.1f MiB (version-control trees gzipped, other files by Content-Length), %d files without a Content-Length\n", p, c[p], s[p] / 1048576, n[p] }' \
    "$state/results.tsv"
  awk -F'\t' '$1 == "missing" || $1 == "failed" { printf "%s: [%s] %s %s (%s): %s\n", $1, $2, $3, $4, $5, $7 }' "$state/results.tsv"
  echo "debian: $dsrc $dver, $(awk '{ s += $3 } END { printf "%.1f MiB", s / 1048576 }' "$cache/debian/uris")"
  echo "debian: $bsrc $bver, $(awk '{ s += $3 } END { printf "%.1f MiB", s / 1048576 }' "$cache/busybox/uris")"
  vcs_records | awk -F'\t' '$7 == 1 { printf "unpinned: [%s] %s: %s (%s)\n", $1, $2, $3, $6 }'
  cargo_records | awk -F'\t' '{ printf "cargo vendor: [%s] %s %s: %d crates\n", $1, $2, $3, $5 }'
  echo "details: $state/results.tsv, $state/vcs, $state/cargo"
  [ "$nmissing" = 0 ] || exit 1
  exit 0
fi

for f in $(awk -F'\t' '$1 == "ok" { print $2 "/" $3 "-" $4 ".src.tar.gz" }' "$state/results.tsv"); do
  link "$cache/srcpkg/$f" "$stage/${f/#fex\//fex-x86/}"
done

step "SOURCES.md"
codes() { printf '`%s`, ' "$@" | sed 's/, $//'; }
table() {
  echo '| Source package | Version | Binary packages | PKGBUILD from | Size |'
  echo '|---|---|---|---|---|'
  awk -F'\t' -v p="$1" '$1 == "ok" && $2 == p { gsub(",", ", ", $5)
    printf "| %s | %s | %s | %s%s | %s |\n", $3, $4, $5, $6, ($7 ? "<br>" $7 : ""),
      ($8 < 1048576 ? sprintf("%d KiB", $8 / 1024 + 1) : sprintf("%.1f MiB", $8 / 1048576)) }' "$state/results.tsv"
}
{
  cat <<EOF
# DuoDeck $version: source code

This archive holds the complete corresponding source code for the DuoDeck $version image, built from DuoDeck commit
\`$commit\`, as GPLv2 section 3(a) and GPLv3 section 6(a) require for the GPL-licensed programs in it. DuoDeck is
GPL-3.0-or-later; every other component keeps its own licence, named in its PKGBUILD or source.

If it was published as \`$name.partNN\` files, join them in order first: \`cat $name.part* > $name\`.

## duodeck/

\`duodeck-$short.tar.gz\`: \`git archive\` of the DuoDeck repository at \`$commit\`: the build scripts (tools/), the
device configuration, kernel config fragment and patches (devices/$DEVICE_NAME/), the root filesystem overlay and the
PKGBUILDs of the packages DuoDeck builds itself (packages/).

## linux/

- \`linux-$KERNEL_VERSION.tar.xz\`: $kurl (sha256 \`$KERNEL_SHA256\`).
- \`rocknix-$rshort-linux.tar.gz\`: [ROCKNIX]($ROCKNIX_GIT) at \`$ROCKNIX_COMMIT\`, the paths
  $(codes $kernel_paths). tools/build-kernel.sh applies those patches in order, adds the generic DSI panel
  driver and device trees, and configures the kernel with ROCKNIX's $ROCKNIX_SOC config plus
  devices/$DEVICE_NAME/kernel.config.

## u-boot/

The image's bootloader is sectors 64 to 32767 of $UBOOT_IMAGE_URL (sha256 \`$UBOOT_IMAGE_SHA256\`): ROCKNIX's
\`u-boot-Specific\` package for $ROCKNIX_SOC at \`$ROCKNIX_COMMIT\`.

- \`u-boot-$uver.tar.gz\`: U-Boot $uver, the tarball that package builds from ($uurl, sha256 \`$usha\`, as pinned in
  its package.mk). It is \`git archive\` of commit \`$ucommit\`, which the official $UBOOT_GIT tag $uver points to.
- \`rocknix-$rshort-u-boot.tar.gz\`: ROCKNIX at \`$ROCKNIX_COMMIT\`, the paths $(codes $uboot_paths):
  the package with its patches and build steps, and the rkhelper and mkimage scripts that assemble the loader.
- Not included, not GPL: the Rockchip binaries linked into the loader, \`$bl31\` (BL31) and \`$ddr\` (DDR init),
  from https://github.com/rockchip-linux/rkbin at \`$rkbin\`, directory bin/rk35/, under Rockchip's rkbin licence.

## Packages DuoDeck builds (not in this archive)

Their PKGBUILDs and patches are in duodeck/packages/; the upstream sources are the exact versions and commits pinned
below. A package built from a local file names the tag its build script pins. Installed in this image: $(awk '{ printf "%s%s %s", (NR > 1 ? ", " : ""), $1, $2 }' "$state/own-installed").

| Package | Version | Upstream sources |
|---|---|---|
EOF
  for f in "$state"/own/*.srcinfo; do
    awk -F' = ' '$1 == "pkgbase" { b = $2 } $1 == "\tepoch" { e = $2 ":" } $1 == "\tpkgver" { v = $2 }
      $1 == "\tpkgrel" { r = $2 } $1 == "\turl" { u = $2 }
      $1 ~ /^\tsource/ && $2 ~ /:\/\// { sub(/^[^:]*::/, "", $2); s = s (s ? "<br>" : "") $2 }
      END { printf "| %s | %s | %s |\n", b, e v "-" r, s ? s : u }' "$f"
  done
  cat <<EOF

## arch/

Arch Linux ARM packages in the image. Each \`<pkgbase>-<version>.src.tar.gz\` holds, in one directory, what the
PKGBUILD the package was built from lists:

- the PKGBUILD and its local files, unchanged (\`makepkg --source\`);
- every upstream file it downloads, checked against the PKGBUILD's checksums by makepkg. Upstream PGP signatures are
  included where the PKGBUILD lists them, but were not verified;
- every git or Mercurial source as \`<name>-<commit>.tar\`: the tree makepkg checks out, without its history.
  \`<name>\` is the directory makepkg gives that source. Git submodules are included at the commit their superproject
  records, in the archive of the source the PKGBUILD lists for them, or else as \`<superproject>_<path>-<commit>.tar\`.
  Every one is listed under "Version-control sources" below;
- for a PKGBUILD that runs \`cargo fetch\`, the Rust crates it downloads, as \`<pkgbase>-<dir>-cargo-vendor.tar\`. See
  "Rust crates" below.

EOF
  table arch
  cat <<EOF

## fex-x86/

The x86_64 Arch Linux packages in the FEX root (/usr/share/duodeck/fex-mesa.sqfs), from Arch Linux Archive packages;
same format as arch/.

EOF
  table fex
  cat <<EOF

## Version-control sources

Each git tree is \`git archive\` of the commit, with \`export-ignore\` and \`export-subst\` turned off so that it matches
a checkout. Mercurial trees are \`hg archive\` of the revision. Rows marked **unpinned** follow a branch, not a tag
or commit: the commit given is the one this archive was made from.

| Part | Source package | PKGBUILD source | File | Commit | Note |
|---|---|---|---|---|---|
EOF
  vcs_records | awk -F'\t' '{ gsub(/\|/, "\\|", $3); printf "| %s | %s | `%s` | `%s` | `%s` | %s%s |\n", $1, $2, $3, $4, $5,
    ($7 == 1 ? "**unpinned** " : ""), $6 }'
  cat <<EOF

## Rust crates

A PKGBUILD that runs \`cargo fetch\` in \`prepare()\` downloads Rust crates that its own source files do not hold.
For each such package, \`<pkgbase>-<dir>-cargo-vendor.tar\` is \`cargo vendor --locked --versioned-dirs\` of
\`<dir>/Cargo.lock\` as \`prepare()\` leaves it (rav1e's PKGBUILD replaces the upstream lock with its own first).
Cargo checks every crate against the checksum in that lock. Unpack it in the directory that holds \`<dir>\`: it adds
\`<dir>/cargo-vendor/\` and \`<dir>/cargo-vendor.toml\`. Pass \`--config cargo-vendor.toml\` to cargo, or add the
file's contents to \`.cargo/config.toml\`, and the build needs no network. The crates cover every platform the lock
names, not only aarch64.

| Part | Source package | Cargo.lock | File | Crates |
|---|---|---|---|---|
EOF
  cargo_records | awk -F'\t' '{ printf "| %s | %s | `%s` | `%s` | %s |\n", $1, $2, $3, $4, $5 }'
  cat <<EOF

## debian/

\`/usr/local/bin/duodeck-screenshot\` is linked statically, in rootfs/Dockerfile's \`tools\` stage on
\`debian:trixie-slim\` (\`gcc -static\`), so it carries code from Debian's GNU C Library.$([ -z "$tools_so" ] || printf '%s' " The same stage builds
$tools_so, which link glibc's \`crti.o\` and \`crtn.o\`, and \`libc_nonshared.a\` where they use it, from the same
package.")

$(for f in "$cache/debian/$dsrc-$dver"/*; do printf -- '- `%s`\n' "$(basename "$f")"; done)

Debian's \`$dsrc\` source package $dver, as \`apt-get source $dsrc=$dver\` downloads it from deb.debian.org, its
hashes checked against Debian's signed trixie index. Installed in that stage:
$(deb_row '^libc6-dev$'). $([ "$pinned" = 1 ] && echo "This is the version the image was built with, from its
\`/usr/share/duodeck/duodeck-screenshot.debian.tsv\`." || echo "Not checked against the image: the tools stage installs whatever trixie has at build time.")

Also linked into the binary, not included: \`crtbeginT.o\`, \`crtend.o\`, \`libgcc.a\` and \`libgcc_eh.a\` from
$(deb_row '^libgcc-'), under GPL-3.0-or-later with the GCC Runtime Library Exception, which allows that without
source. Its kernel headers (\`drm/\`, \`linux/dma-buf.h\`) come from $(deb_row '^linux-libc-dev$'); they hold no
linked code.

$(for f in "$cache/busybox/$bsrc"/*; do printf -- '- `%s`\n' "$(basename "$f")"; done)

Debian's \`$bsrc\` source package $bver, fetched the same way: the source of \`/bin/busybox\` in \`/boot/update/initrd\`,
the system update installer, from $bpkg $bbin. $([ "$bbpinned" = 1 ] && echo "This is the version the image was built with, from its
\`/usr/share/duodeck/update/busybox.debian.tsv\`." || echo "Not checked against the image: the image builder installs whatever trixie has at build time.")
EOF
  if [ "$nmissing" != 0 ]; then
    cat <<EOF

## Missing

| Part | Source package | Version | Binary packages | Reason |
|---|---|---|---|---|
EOF
    awk -F'\t' '$1 == "missing" || $1 == "failed" { gsub(",", ", ", $5); printf "| %s | %s | %s | %s | %s |\n", $2, $3, $4, $5, $7 }' \
      "$state/results.tsv"
  fi
} >"$stage/SOURCES.md"
cp "$stage/SOURCES.md" "$outdir/SOURCES.md"

step "$name"
size=$(du -sAk "$stage" | cut -f1)
space_ok "$size" || exit 3
rm -f "$outdir/$name" "$outdir/$name".part*
(cd "$stage" && find . -type f | sed 's|^\./||' | sort) >"$state/files"
COPYFILE_DISABLE=1 tar --no-mac-metadata --uid 0 --gid 0 --uname root --gname root -cf - -C "$stage" -T "$state/files" |
  split -b "${SPLIT_MIB}m" -a 2 -d - "$outdir/$name.part"
parts=("$outdir/$name".part*)
[ ${#parts[@]} = 1 ] && mv "${parts[0]}" "$outdir/$name"
ls -l "$outdir/SOURCES.md" "$outdir/$name"*
echo "free: $(gb "$(avail_kb)") GB; this run used $(gb $((start_free - $(avail_kb)))) GB"
if [ "$nmissing" != 0 ]; then
  echo "$nmissing source packages missing; see the Missing section of SOURCES.md" >&2
  exit 1
fi
