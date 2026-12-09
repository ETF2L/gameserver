#!/usr/bin/env perl
# Copyright 2026 ETF2L Contributors, davenonymous
#
# The healthcheck of the TF2 images: exits 0 when the server is healthy and 1
# otherwise, printing what it found. See the POD at the end.
use v5.36;
use Feature::Compat::Try;
use Readonly;
use Games::TF2::Server::Rcon;
use Games::TF2::Server::Rcon::Status;

Readonly my $PLUGIN_LIST_FILE => "$ENV{SERVER_DIR}/healthcheck-plugins.txt";
Readonly my $RCON_TIMEOUT     => 10;

# The plugins the image says must run, from its plugin list: SourceMod plugin
# files below addons/sourcemod/plugins/ and Metamod plugin files below tf/
# without their suffix.
sub readPluginList() {
	my %plugins = (sourcemod => [], metamod => []);
	return \%plugins unless -e $PLUGIN_LIST_FILE;
	open(my $fh, '<', $PLUGIN_LIST_FILE) or die "Cannot read $PLUGIN_LIST_FILE: $!\n";
	while (my $line = <$fh>) {
		next if $line =~ /\A\s*(?:#|\z)/;
		my ($kind, $file) = $line =~ /\A(sourcemod|metamod):(\S+)\s*\z/ or die "$PLUGIN_LIST_FILE line $.: expected sourcemod:FILE or metamod:FILE\n";
		push $plugins{$kind}->@*, $file;
	}
	close($fh);
	return \%plugins;
}

sub checkStatus($status, $statusText, $checkSteam) {
	say 'hostname: ', $status->hostname;
	say 'map: ',      $status->map;
	say 'players: ',  scalar(grep { !$_->bot } $status->players), '/', $status->max_players;
	return () unless $checkSteam;
	my @problems;
	push @problems, q(the server has no Steam ID: it is not connected to Steam) unless $statusText      =~ /^steamid\s*:\s*\[[A-Z]:\d+:\d+(?::\d+)?\]/m;
	push @problems, 'the server is not VAC secured'                             unless $status->version =~ /(?<!in)secure\s*\z/;
	return @problems;
}

sub checkSourcemodPlugins($rcon, $plugins) {
	return () unless $plugins->@*;
	my @problems;
	push @problems, 'SourceMod lists failed plugins'    if $rcon->run('sm plugins list') =~ /^Errors:/m;
	push @problems, 'SourceMod lists failed extensions' if $rcon->run('sm exts list')    =~ /<FAILED>/;
	foreach my $plugin ($plugins->@*) {
		push @problems, "SourceMod plugin $plugin is not running" unless $rcon->run("sm plugins info $plugin") =~ /Status: running/;
	}
	return @problems;
}

sub checkMetamodPlugins($rcon, $plugins) {
	return () unless $plugins->@*;
	my $list = $rcon->run('meta list');
	my @problems;
	push @problems, 'Metamod:Source lists failed plugins' if $list =~ /^\s*\[\d+\] </m;
	my %runningFiles;
	foreach my $id ($list =~ /^\s*\[0*(\d+)\]/mg) {
		my $info = $rcon->run("meta info $id");
		next unless $info =~ /^Plugin $id is running\./m;
		$runningFiles{$1} = 1 if $info =~ m{^File: .*?/tf/(\S+?)(?:_i486)?\.so\s*$}m;
	}
	foreach my $plugin ($plugins->@*) {
		push @problems, "Metamod plugin $plugin is not running" unless $runningFiles{$plugin};
	}
	return @problems;
}

sub main() {
	my $plugins = readPluginList();
	my $host    = ($ENV{IP} // '127.0.0.1') =~ s/\A0\.0\.0\.0\z/127.0.0.1/r;
	my $rcon    = Games::TF2::Server::Rcon->new(host => $host, port => $ENV{PORT}, password => $ENV{RCON_PASSWORD}, timeout => $RCON_TIMEOUT);

	my $statusText = $rcon->run('status');
	my @problems   = (
		checkStatus(Games::TF2::Server::Rcon::Status->parse($statusText), $statusText, ($ENV{HEALTHCHECK_STEAM} // '') eq '1'),
		checkSourcemodPlugins($rcon, $plugins->{sourcemod}),
		checkMetamodPlugins($rcon, $plugins->{metamod}),
	);
	say "unhealthy: $_" foreach @problems;
	return @problems ? 1 : 0;
}

no warnings qw(experimental::try);

try {
	exit main();
}
catch ($error) {
	say "unhealthy: $error";
	exit 1;
}

__END__

=head1 NAME

healthcheck.pl - the healthcheck of the ETF2L TF2 images

=head1 DESCRIPTION

Asks the server over RCON (C<IP>, C<PORT>, C<RCON_PASSWORD> of the
environment) and is healthy when:

=over

=item *

C<status> answers with a map loaded. Its host name, map and player count are
printed.

=item *

with C<HEALTHCHECK_STEAM=1> only: the server is connected to Steam (it has a
Steam ID, from its C<SERVER_TOKEN> or an anonymous one) and VAC secured. Both
fail on LAN servers and while Steam is unreachable, so they are off by
default.

=item *

every plugin of the image's plugin list runs, if the image has one.

=back

=head1 PLUGIN LIST

An image built on the TF2 images lists the plugins that must run in
F</home/tf2/server/healthcheck-plugins.txt>, one per line; empty lines and
lines starting with C<#> are skipped:

    sourcemod:basechat.smx
    metamod:addons/sourcemod/bin/sourcemod_mm

C<sourcemod:FILE> is a plugin file below F<addons/sourcemod/plugins/>, which
C<sm plugins info> must report as running. C<metamod:FILE> is a Metamod plugin
file below F<tf/> without its suffix (F<.so> or F<_i486.so>), which C<meta
info> must report as running.

With a SourceMod plugin in the list, SourceMod must also list no failed plugin
and no failed extension; with a Metamod plugin in the list, Metamod:Source must
list no failed plugin.

=cut
