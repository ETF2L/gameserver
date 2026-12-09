#!/usr/bin/env bash
# Copyright 2026 ETF2L Contributors, davenonymous
#
# Starts the TF2 server of the image: writes every *.template below tf/cfg/
# with the container's environment filled in (server.cfg among them), then
# runs srcds_run with the ports and options of the environment and the
# arguments of the container, under a pseudo terminal so its console behaves
# as on a terminal. On SIGTERM it asks the server to quit over RCON, waits for
# it and exits with status 0.
set -euo pipefail

render_templates() {
	find "$SERVER_DIR/tf/cfg" -follow -type f -name '*.template' -print0 |
		while IFS= read -r -d '' template; do
			envsubst < "$template" > "${template%.template}"
		done
}

# shellcheck disable=SC2317 # runs from the TERM trap
quit_server() {
	stopping=1
	echo "*** Stopping ***"
	# The server closes the connection as it quits, before it answers.
	perl -MGames::TF2::Server::Rcon -MFeature::Compat::Try -e '
		no warnings qw(experimental::try);
		my $rcon = Games::TF2::Server::Rcon->new(host => $ARGV[0], port => $ARGV[1], password => $ARGV[2], timeout => 10);
		try { $rcon->run("quit") }
		catch ($error) { die $error unless ref $error && $error->isa("Games::TF2::Demo::Error::Network") }
	' "${IP/0.0.0.0/127.0.0.1}" "$PORT" "$RCON_PASSWORD" || echo "Could not send quit over RCON" >&2
}

render_templates

arguments=(-game tf -secured)
[ "$ENABLE_FAKE_IP" != 1 ] || arguments+=(-enablefakeip)
[ -z "$SERVER_TOKEN" ] || arguments+=(+sv_setsteamaccount "$SERVER_TOKEN")
arguments+=(
	-ip "$IP"
	-port "$PORT"
	+clientport "$CLIENT_PORT"
	-steamport "$STEAM_PORT"
	+tv_port "$STV_PORT"
	-strictportbind
	-norestart
	"$@"
)
command=$(printf '%q ' "$SERVER_DIR/$SRCDS_EXEC" "${arguments[@]}")

stopping=0
script --quiet --flush --return --command "$command" /dev/null &
server=$!
trap 'quit_server' TERM
# wait returns early when the trap runs; then wait for the server to end.
status=0
wait "$server" || status=$?
while kill -0 "$server" 2> /dev/null; do
	status=0
	wait "$server" || status=$?
done
# srcds aborts while it quits (core dumped), so a stop that was asked for ends
# the container successfully; an unasked end keeps the server's exit status.
[ "$stopping" = 0 ] || exit 0
exit "$status"
