#!/usr/bin/env fish
# fork: publishes the fork's Android app: a FOSS, signed arm64 APK, a git tag, and a release with
# the APK on Disroot and GitHub (for Obtainium). Codeberg gets the code.
#
#   fish tools/release.fish [REVISION]
#
# The version is upstream's (app/pubspec.yaml) plus the fork revision, default 1:
# 1.19.2+67 becomes versionName 1.19.2-r1 and versionCode 6701. Raise REVISION for a new fork
# release on the same upstream version.
#
# Needs ~/.secrets/localsend-android.jks and .pass (the release key: never lose it, or installed
# copies can no longer update), and a token per host in ~/.secrets/disroot.token and
# github.token. Tokens and the key password are only read inside commands, never printed.

set root (path resolve (status dirname)/..)
cd $root; or exit 1
set rev 1
set -q argv[1]; and set rev $argv[1]

set upstream (string match -rg '^version: (\S+)' < app/pubspec.yaml)
set name (string split + $upstream)[1]-r$rev
set code (math (string split + $upstream)[2] \* 100 + $rev)
set tag v$name
set apk dist/localsend-android-$name.apk

if test -n "$(git status --porcelain)"
    echo "Commit everything first." >&2
    exit 1
end
set tagged false
if git rev-parse -q --verify refs/tags/$tag >/dev/null
    if test (git rev-parse "$tag^{commit}") != (git rev-parse HEAD)
        echo "$tag exists on another commit: raise the revision." >&2
        exit 1
    end
    set tagged true
end

# The FOSS build strips in-app purchases in place; everything is restored afterwards.
function restore --on-event fish_exit
    git -C $root checkout -q -- app pubspec.lock
    git -C $root clean -qfd app/lib
    rm -f $root/app/android/key.properties
end
sh support/scripts/remove_proprietary_dependencies.sh >/dev/null; or exit 1
printf 'storeFile=%s\nkeyAlias=localsend\nstorePassword=%s\nkeyPassword=%s\n' \
    $HOME/.secrets/localsend-android.jks (cat ~/.secrets/localsend-android.pass) (cat ~/.secrets/localsend-android.pass) \
    > app/android/key.properties

cd app
set -x ANDROID_HOME $HOME/.local/share/android-sdk
mise exec -- flutter pub get >/dev/null; or exit 1
mise exec -- dart run build_runner build -d >/dev/null; or exit 1
mise exec -- dart run slang >/dev/null; or exit 1
mise exec -- flutter build apk --release --target-platform android-arm64 --build-name $name --build-number $code; or exit 1
cd $root
mkdir -p dist
for old in dist/*.apk; rm $old; end
cp app/build/app/outputs/flutter-apk/app-release.apk $apk
$HOME/.local/share/android-sdk/build-tools/37.0.0/apksigner verify $apk; or begin
    echo "The APK is not signed: is the release key in ~/.secrets?" >&2
    exit 1
end

test $tagged = true; or git tag -a $tag -m "LocalSend for Android (fork) $name"
git push -q origin main $tag; or exit 1

# The mirrors only ever get what Disroot has. GitHub carries the APK for Obtainium, as Disroot asks for a
# login; Codeberg gets the code alone.
set cache $HOME/.local/state/codeberg-mirrors/localsend.git
if not test -d $cache
    git clone -q --mirror ssh://git@git.disroot.org/souzaricardo/localsend.git $cache
    # Codeberg's host keys are kept apart from ~/.ssh, as for every mirror cache.
    git -C $cache config core.sshCommand "ssh -o UserKnownHostsFile=$HOME/.local/state/codeberg-mirrors/known_hosts -o StrictHostKeyChecking=yes"
end
# Disroot asks for a login over HTTPS, so this reads it as every push does.
git -C $cache -c core.sshCommand=ssh fetch -q --prune origin; or exit 1
# Git reads the token itself, so it is in no command line.
set login '!f() { echo username=CommanderSouza; echo "password=$(cat ~/.secrets/github.token)"; }; f'
git -C $cache -c credential.helper= -c credential.helper=$login push -q https://github.com/CommanderSouza/localsend.git main $tag; or exit 1
git -C $cache push -q git@codeberg.org:souzaricardo/localsend.git main $tag
or echo "Codeberg did not take the code: go on without it." >&2

set notes "LocalSend for Android, fork $name: keeps receiving in the background. Install or update with Obtainium, or download the APK below."
set data (printf '{"tag_name":"%s","name":"%s","body":"%s"}' $tag $name $notes)

set api https://git.disroot.org/api/v1/repos/souzaricardo/localsend
set id (curl -sf -X POST $api/releases -H "Authorization: token $(cat $HOME/.secrets/disroot.token)" \
    -H 'Content-Type: application/json' -d $data | string match -rg '"id":\s*(\d+)' | head -n 1)
test -n "$id"
and curl -sf -X POST "$api/releases/$id/assets?name="(path basename $apk) -H "Authorization: token $(cat $HOME/.secrets/disroot.token)" \
    -F attachment=@$apk >/dev/null
and echo "Released $tag on https://git.disroot.org/souzaricardo/localsend/releases"
or echo "The release on Disroot failed." >&2

set id (curl -sf -X POST https://api.github.com/repos/CommanderSouza/localsend/releases \
    -H "Authorization: Bearer $(cat $HOME/.secrets/github.token)" -d $data | string match -rg '"id":\s*(\d+)' | head -n 1)
test -n "$id"
and curl -sf -X POST "https://uploads.github.com/repos/CommanderSouza/localsend/releases/$id/assets?name="(path basename $apk) \
    -H "Authorization: Bearer $(cat $HOME/.secrets/github.token)" \
    -H 'Content-Type: application/vnd.android.package-archive' --data-binary @$apk >/dev/null
and echo "Released $tag on https://github.com/CommanderSouza/localsend/releases"
or echo "The release on GitHub failed." >&2
