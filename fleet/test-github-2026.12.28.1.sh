#!/usr/bin/env bash
set -euo pipefail
umask 077

die() { echo "$*" >&2; exit 1; }
role=${1:-}
case "$role:$(uname -s)" in
  owner:Darwin)
    [ "$#" -eq 1 ] || die "Usage: bash trial.sh owner"
    [ ! -e "$HOME/.config/nibiru-fleet/host.json" ] && [ ! -d "$HOME/.local/share/nibiru-fleet" ] ||
      die "Use a separate macOS user, not the Fleet account."
    case "$(uname -m)" in
      arm64) arch=arm64; hash=0de64bba4c7b420e6f3d6873da8d786c60c20f3879f62265243f9739fa05eb53 ;;
      x86_64) arch=x64; hash=86395c6bf6a9a0fb67e188fae423c924cd52588e928a8923a5a0b506d2e96edf ;;
      *) die "Unsupported Mac architecture." ;;
    esac
    ;;
  client:Linux)
    [ "$#" -eq 2 ] && [[ "$2" =~ ^[a-z0-9][a-z0-9-]+\.[a-z0-9]+$ ]] || die "Usage: bash trial.sh client TRIAL_ID"
    cli="$HOME/.local/share/mise/installs/http-devtunnel/1.0/devtunnel"
    [ -x "$cli" ] || die "Fleet devtunnel CLI not found."
    ;;
  *) die "Use owner on a separate Mac user or client on the Linux controller." ;;
esac

/usr/bin/perl -MJSON::PP -e 1
work=$(mktemp -d)
created=
signed_in=false
dt() {
  /usr/bin/perl -e 'alarm shift; exec @ARGV or die "Cannot launch devtunnel: $!"' "$1" "$cli" "${@:2}"
}
cleanup() {
  if [ -n "$created" ]; then
    dt 8 delete "$created" -f || echo "Could not delete $created; it expires in one hour." >&2
  fi
  if $signed_in; then
    dt 8 user logout >/dev/null || echo "Trial sign-out failed; check the trial account." >&2
  fi
  rm -rf -- "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
cd "$work"
if [ "$role" = owner ]; then
  cli="$work/devtunnel"
  curl -fsS --connect-timeout 8 --max-time 60 "https://tunnelsassetsprod.blob.core.windows.net/cli/osx-$arch-devtunnel" -o "$cli"
  printf '%s  devtunnel\n' "$hash" | shasum -a 256 -c -
  chmod 700 "$cli"
else
  export HOME="$work" XDG_DATA_HOME="$work/.local/share" XDG_CONFIG_HOME="$work/.config" XDG_CACHE_HOME="$work/.cache"
  export DBUS_SESSION_BUS_ADDRESS="unix:path=$work/bus"
  mkdir -p "$XDG_DATA_HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME"
fi

dt 8 user show >/dev/null
dt 8 user show -j | /usr/bin/perl -MJSON::PP -0777 -e 'die "Use a signed-out trial profile.\n" unless decode_json(scalar <STDIN>)->{status} eq "Not logged in"'
echo "Sign in with your own GitHub account. Keep the device code private."
dt 180 user login -g -d </dev/tty
signed_in=true
dt 8 user show -j | /usr/bin/perl -MJSON::PP -0777 -e '
  my $u = decode_json(scalar <STDIN>);
  die "GitHub sign-in failed.\n" unless lc($u->{provider}) eq "github" && $u->{status} eq "Logged in";
  print "GitHub account: $u->{username}\n";'

if [ "$role" = client ]; then
  dt 12 show "$2" -j | /usr/bin/perl -MJSON::PP -0777 -e '
    my $t = decode_json(scalar <STDIN>)->{tunnel};
    die "Not an unhosted Fleet trial.\n" unless $t->{tunnelId} eq $ARGV[0] &&
      defined $t->{hostConnections} && $t->{hostConnections} eq "0" && grep { $_ eq "fleet-github-trial" } @{$t->{labels}};
    print "Trial inspection allowed; no active host.\n";' "$2"
  dt 12 port show "$2" -p 2415 >/dev/null
  echo "Port 2415 inspection allowed. No SSH connection was attempted."
  exit 0
fi

echo "Create a one-hour, unhosted Bitcadia trial? No local ports will be opened. [y/N]"
read -r answer </dev/tty
[[ "$answer" = y || "$answer" = Y ]] || die "Cancelled."
id=$(dt 12 create -l fleet-github-trial --expiration 1h -j | /usr/bin/perl -MJSON::PP -0777 -e '
  my $j = decode_json(scalar <STDIN>); print ($j->{tunnel}{tunnelId} // $j->{tunnelId});')
[[ "$id" =~ ^[a-z0-9][a-z0-9-]+\.[a-z0-9]+$ ]] || die "Missing trial ID. Any new tunnel expires in one hour."
created=$id
dt 10 port create "$id" -p 2415 >/dev/null
dt 10 access create "$id" --org Bitcadia --scopes inspect --expiration 1h >/dev/null
dt 10 access create "$id" -p 2415 --org Bitcadia --scopes connect --expiration 1h >/dev/null
dt 10 access list "$id" -p 2415 -j | /usr/bin/perl -MJSON::PP -0777 -e '
  my $entries = decode_json(scalar <STDIN>)->{accessControlEntries};
  my %seen;
  for my $e (@$entries) {
    my $scope = $e->{isInherited} ? "inspect" : "connect";
    die "Unexpected trial grant.\n" unless lc($e->{provider}) eq "github" && lc($e->{type}) eq "organizations" &&
      !$e->{isDeny} && !$e->{isInverse} && @{$e->{subjects}} == 1 && lc($e->{subjects}[0]) =~ /^(bitcadia|6827953)$/ &&
      @{$e->{scopes}} == 1 && $e->{scopes}[0] eq $scope && !$seen{$scope}++;
  }
  die "Missing Bitcadia grants.\n" unless $seen{inspect} && $seen{connect};'
echo "Trial ID: $id (unhosted, expires in one hour)"
created=
