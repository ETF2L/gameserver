#!/usr/bin/env perl
# Copyright 2026 ETF2L Contributors, davenonymous
#
# Computes the update from a base TF2 server install to a newer one as files to
# put over the base, so that the base plus those files serves exactly the newer
# build. See the POD at the end, or run it with --help.
use v5.36;
use Object::Pad 0.800;
use Feature::Compat::Try;
use Getopt::Pad;
use Readonly;
use Compress::Zlib qw(crc32);
use Digest::MD5    qw(md5);
use Digest::SHA;
use File::Basename qw(dirname);
use File::Copy     qw(copy);
use File::Find     qw(find);
use File::Path     qw(make_path);
use JSON::PP;

Readonly my $VPK_SIGNATURE        => 0x55AA1234;
Readonly my $ARCHIVE_IN_DIRECTORY => 0x7FFF;
Readonly my $ENTRY_TERMINATOR     => 0xFFFF;
Readonly my $FRACTION_SIZE        => 0x100000;
Readonly my $ENTRY_HEADER_SIZE    => 18;
Readonly my $FRACTION_RECORD_SIZE => 28;
Readonly my $SELF_HASHES_SIZE     => 48;
Readonly my $V1_HEADER_SIZE       => 12;
Readonly my $V2_HEADER_SIZE       => 28;
Readonly my $READ_BLOCK_SIZE      => 1 << 20;

# One file inside a VPK: its CRC32, the bytes stored in the directory file
# itself (preload) and where the rest lives.
class VpkEntry {
	field $crc     : param : reader;
	field $preload : param : reader;
	field $archive : param : reader;
	field $offset  : param : reader;
	field $length  : param : reader;

	method size() {
		return length($preload) + $length;
	}

	method isInDirectoryFile() {
		return $archive == $ARCHIVE_IN_DIRECTORY;
	}

	method hasSameContentAs($other) {
		return $crc == $other->crc && $self->size == $other->size;
	}

	method isIdenticalTo($other) {
		return
			 $self->hasSameContentAs($other)
		  && $preload eq $other->preload
		  && $archive == $other->archive
		  && $offset == $other->offset
		  && $length == $other->length;
	}
}

# A VPK directory file (xxx_dir.vpk, version 1 or 2) with the chunk files
# (xxx_NNN.vpk) beside it.
class VpkDirectory {
	use Compress::Zlib qw(crc32);

	field $path         : param : reader;
	field $entries      : reader = {};
	field $chunkRecords : reader = [];
	field $bytes;
	field $embeddedDataStart;

	ADJUST {
		die "$path is not a VPK directory file (xxx_dir.vpk)\n" unless $path =~ /_dir\.vpk\z/;
		open(my $fh, '<:raw', $path) or die "Cannot read $path: $!\n";
		local $/;
		$bytes = <$fh>;
		close($fh);

		my ($signature, $version, $treeSize) = unpack('VVV', $bytes);
		die "$path has no VPK signature\n"                     unless defined $signature && $signature == $VPK_SIGNATURE;
		die "$path has the unsupported VPK version $version\n" unless $version == 1 || $version == 2;
		my $headerSize = $version == 1 ? $V1_HEADER_SIZE : $V2_HEADER_SIZE;
		my ($embeddedSize, $chunkRecordsSize) = $version == 2 ? unpack('x12VV', $bytes) : (0, 0);

		$embeddedDataStart = $headerSize + $treeSize;
		$entries           = $self->parseTree($headerSize, $embeddedDataStart);
		$chunkRecords      = $self->parseChunkRecords($embeddedDataStart + $embeddedSize, $chunkRecordsSize);
	}

	method parseTree($start, $end) {
		my %parsed;
		my $position   = $start;
		my $readString = sub {
			my $stringEnd = index($bytes, "\0", $position);
			die "$path: unterminated string in the directory tree\n" if $stringEnd < 0 || $stringEnd >= $end;
			my $string = substr($bytes, $position, $stringEnd - $position);
			$position = $stringEnd + 1;
			return $string;
		};
		while (length(my $extension = $readString->())) {
			while (length(my $directory = $readString->())) {
				while (length(my $name = $readString->())) {
					my ($crc, $preloadSize, $archive, $offset, $length, $terminator) = unpack("x${position}VvvVVv", $bytes);
					die "$path: bad entry terminator for $directory/$name.$extension\n" unless $terminator == $ENTRY_TERMINATOR;
					my $preload = substr($bytes, $position + $ENTRY_HEADER_SIZE, $preloadSize);
					$position += $ENTRY_HEADER_SIZE + $preloadSize;
					$parsed{joinEntryPath($directory, $name, $extension)} = VpkEntry->new(
						crc     => $crc,
						preload => $preload,
						archive => $archive,
						offset  => $offset,
						length  => $length,
					);
				}
			}
		}
		return \%parsed;
	}

	method parseChunkRecords($start, $size) {
		die "$path: the chunk hash section is not a whole number of records\n" if $size % $FRACTION_RECORD_SIZE;
		return [ map { [ unpack('VVVa16', substr($bytes, $start + $_ * $FRACTION_RECORD_SIZE, $FRACTION_RECORD_SIZE)) ] } 0 .. $size / $FRACTION_RECORD_SIZE - 1 ];
	}

	method chunkPath($archive) {
		return sprintf('%s_%03d.vpk', $path =~ s/_dir\.vpk\z//r, $archive);
	}

	method highestArchive() {
		my @archives = grep { $_ != $ARCHIVE_IN_DIRECTORY } map { $_->archive } values $entries->%*;
		die "$path references no chunk file\n" unless @archives;
		return (sort { $b <=> $a } @archives)[0];
	}

	# The full contents of an entry, checked against its CRC.
	method readEntry($entryPath) {
		my $entry = $entries->{$entryPath} // die "$path has no entry $entryPath\n";
		my $body  = '';
		if ($entry->isInDirectoryFile) {
			$body = substr($bytes, $embeddedDataStart + $entry->offset, $entry->length);
		}
		elsif ($entry->length) {
			$body = readFileRange($self->chunkPath($entry->archive), $entry->offset, $entry->length);
		}
		my $data = $entry->preload . $body;
		die "$path: $entryPath does not match its CRC\n" unless crc32($data) == $entry->crc;
		return $data;
	}

	sub joinEntryPath($directory, $name, $extension) {
		my $prefix = $directory eq ' ' ? '' : "$directory/";
		my $suffix = $extension eq ' ' ? '' : ".$extension";
		return "$prefix$name$suffix";
	}

	sub readFileRange($file, $offset, $length) {
		open(my $fh, '<:raw', $file) or die "Cannot read $file: $!\n";
		sysseek($fh, $offset, 0)     or die "Cannot seek in $file: $!\n";
		my $read = sysread($fh, my $data, $length);
		die "Short read in $file at $offset: wanted $length bytes\n" unless defined $read && $read == $length;
		close($fh);
		return $data;
	}
}

sub splitEntryPath($entryPath) {
	my ($directory, $file)      = $entryPath =~ m{\A(?:(.*)/)?([^/]+)\z} or die "Bad VPK entry path '$entryPath'\n";
	my ($name,      $extension) = $file      =~ /\A(.+)\.([^.]+)\z/ ? ($1, $2) : ($file, ' ');
	return ($directory // ' ', $name, $extension);
}

# The chunk hash records the engine computes for a chunk file: the MD5 of
# every whole megabyte, of the rest, and of an empty rest after a file that
# ends on a megabyte boundary.
sub fractionRecords($chunkFile, $archive) {
	open(my $fh, '<:raw', $chunkFile) or die "Cannot read $chunkFile: $!\n";
	my $size = -s $fh;
	my @records;
	for (my $offset = 0 ; $offset <= $size ; $offset += $FRACTION_SIZE) {
		my $read = sysread($fh, my $piece, $FRACTION_SIZE) // die "Cannot read $chunkFile: $!\n";
		push @records, [ $archive, $offset, $read, md5($piece) ];
	}
	close($fh);
	return \@records;
}

# A VPK version 2 directory file without signature, with the chunk hash
# records and the three self hashes.
sub writeVpkDirectory($file, $entries, $chunkRecords) {
	my %tree;
	foreach my $entryPath (keys $entries->%*) {
		my ($directory, $name, $extension) = splitEntryPath($entryPath);
		$tree{$extension}{$directory}{$name} = $entries->{$entryPath};
	}
	my $treeBytes = '';
	foreach my $extension (sort keys %tree) {
		$treeBytes .= "$extension\0";
		foreach my $directory (sort keys $tree{$extension}->%*) {
			$treeBytes .= "$directory\0";
			foreach my $name (sort keys $tree{$extension}{$directory}->%*) {
				my $entry = $tree{$extension}{$directory}{$name};
				$treeBytes .= "$name\0" . pack('VvvVVv', $entry->crc, length($entry->preload), $entry->archive, $entry->offset, $entry->length, $ENTRY_TERMINATOR) . $entry->preload;
			}
			$treeBytes .= "\0";
		}
		$treeBytes .= "\0";
	}
	$treeBytes .= "\0";

	my $recordBytes = join '', map { pack('VVVa16', $_->@*) } sort { $a->[0] <=> $b->[0] || $a->[1] <=> $b->[1] } $chunkRecords->@*;
	my $head        = pack('V7', $VPK_SIGNATURE, 2, length($treeBytes), 0, length($recordBytes), $SELF_HASHES_SIZE, 0) . $treeBytes;
	my $selfHashes  = md5($treeBytes) . md5($recordBytes);
	$selfHashes .= md5($head . $recordBytes . $selfHashes);

	open(my $fh, '>:raw', $file) or die "Cannot write $file: $!\n";
	print {$fh} $head, $recordBytes, $selfHashes or die "Cannot write $file: $!\n";
	close($fh) or die "Cannot write $file: $!\n";
	return;
}

# The directory of the new build over the base build's chunks: entries the
# base has with the same content keep their base record, every other entry
# moves into one new chunk, entries the new build lacks are gone.
sub rebaseVpk($base, $new, $outputDirectoryFile) {
	my $newArchive = $base->highestArchive + 1;
	my $chunkFile  = sprintf('%s_%03d.vpk', $outputDirectoryFile =~ s/_dir\.vpk\z//r, $newArchive);
	open(my $chunk, '>:raw', $chunkFile) or die "Cannot write $chunkFile: $!\n";
	my %entries;
	my $chunkSize = 0;
	foreach my $entryPath (sort keys $new->entries->%*) {
		my $baseEntry = $base->entries->{$entryPath};
		if (defined $baseEntry && !$baseEntry->isInDirectoryFile && $baseEntry->hasSameContentAs($new->entries->{$entryPath})) {
			$entries{$entryPath} = $baseEntry;
			next;
		}
		my $data = $new->readEntry($entryPath);
		print {$chunk} $data or die "Cannot write $chunkFile: $!\n";
		$entries{$entryPath} = VpkEntry->new(crc => crc32($data), preload => '', archive => $newArchive, offset => $chunkSize, length => length($data));
		$chunkSize += length($data);
	}
	close($chunk) or die "Cannot write $chunkFile: $!\n";

	my @chunkRecords = grep { $_->[0] < $newArchive } $base->chunkRecords->@*;
	@chunkRecords = map { fractionRecords($base->chunkPath($_), $_)->@* } baseArchives($base) unless @chunkRecords;
	if ($chunkSize) {
		push @chunkRecords, fractionRecords($chunkFile, $newArchive)->@*;
	}
	else {
		unlink($chunkFile) or die "Cannot remove $chunkFile: $!\n";
	}
	writeVpkDirectory($outputDirectoryFile, \%entries, \@chunkRecords);
	return {
		chunk          => $newArchive,
		chunkBytes     => $chunkSize,
		changedEntries => scalar(grep { $_->archive == $newArchive } values %entries),
		removedEntries => scalar(grep { !exists $new->entries->{$_} } keys $base->entries->%*),
	};
}

# The base directory already serves every entry of the new build, and no other.
sub servesSameEntries($base, $new) {
	return 0 unless keys $base->entries->%* == keys $new->entries->%*;
	foreach my $entryPath (keys $new->entries->%*) {
		my $baseEntry = $base->entries->{$entryPath};
		return 0 unless defined $baseEntry && $baseEntry->hasSameContentAs($new->entries->{$entryPath});
	}
	return 1;
}

sub baseArchives($base) {
	my %archives = map { $_->archive => 1 } grep { !$_->isInDirectoryFile } values $base->entries->%*;
	return sort { $a <=> $b } keys %archives;
}

# Every entry of the new build resolves to the same content through the
# rewritten directory: from the new chunk, checked by its CRC, or through the
# unchanged base record.
sub verifyRebasedVpk($base, $new, $rebased, $newArchive) {
	my @missing = grep { !exists $rebased->entries->{$_} } keys $new->entries->%*;
	my @extra   = grep { !exists $new->entries->{$_} } keys $rebased->entries->%*;
	die sprintf("%s: %d entries of the new build are missing, %d are extra\n", $rebased->path, scalar @missing, scalar @extra) if @missing || @extra;
	foreach my $entryPath (keys $rebased->entries->%*) {
		my $entry = $rebased->entries->{$entryPath};
		die $rebased->path . ": $entryPath differs from the new build\n" unless $entry->hasSameContentAs($new->entries->{$entryPath});
		if ($entry->archive == $newArchive) {
			$rebased->readEntry($entryPath);
			next;
		}
		my $baseEntry = $base->entries->{$entryPath};
		die $rebased->path . ": $entryPath is neither in the new chunk nor the base record\n" unless defined $baseEntry && $entry->isIdenticalTo($baseEntry);
	}
	return;
}

# Every file, symlink and folder below a root, by relative path.
sub scanTree($root) {
	my %tree;
	find(
		{
			no_chdir => 1,
			wanted   => sub {
				return if $File::Find::name eq $root;
				my $relative = substr($File::Find::name, length($root) + 1);
				my @stat     = lstat($File::Find::name) or die "Cannot stat $File::Find::name: $!\n";
				if (-l _ ) {
					$tree{$relative} = {kind => 'link', target => readlink($File::Find::name)};
				}
				elsif (-f _ ) {
					$tree{$relative} = {kind => 'file', size => $stat[7], mode => $stat[2] & oct(7777)};
				}
				elsif (-d _ ) {
					$tree{$relative} = {kind => 'dir'};
				}
			},
		},
		$root
	);
	return \%tree;
}

# The VPKs that have a directory file and chunk files in both installs, by
# path without _dir.vpk.
sub chunkedVpks($baseTree, $newTree) {
	my $chunked = sub ($tree) {
		my %stems = map { m{\A(.+)_\d{3}\.vpk\z} ? ($1 => 1) : () } keys $tree->%*;
		return grep { exists $tree->{"${_}_dir.vpk"} } keys %stems;
	};
	my %inBase = map { $_ => 1 } $chunked->($baseTree);
	return sort grep { $inBase{$_} } $chunked->($newTree);
}

sub fileDigest($file) {
	return Digest::SHA->new(1)->addfile($file, 'b')->hexdigest;
}

sub isSameFile($baseRoot, $newRoot, $relative, $baseFile, $newFile) {
	die "$relative is a folder in one install and not in the other, which this program does not handle\n" if ($baseFile->{kind} eq 'dir') != ($newFile->{kind} eq 'dir');
	return 1                                                                                              if $newFile->{kind} eq 'dir';
	return 0 unless $baseFile->{kind} eq $newFile->{kind};
	return $baseFile->{target} eq $newFile->{target} if $newFile->{kind} eq 'link';
	return 0 unless $baseFile->{size} == $newFile->{size} && $baseFile->{mode} == $newFile->{mode};
	return fileDigest("$baseRoot/$relative") eq fileDigest("$newRoot/$relative");
}

sub copyIntoOutput($newRoot, $outputRoot, $relative, $file) {
	my $target = "$outputRoot/$relative";
	if ($file->{kind} eq 'dir') {
		make_path($target);
		return 0;
	}
	make_path(dirname($target));
	if ($file->{kind} eq 'link') {
		symlink($file->{target}, $target) or die "Cannot create the symlink $target: $!\n";
		return 0;
	}
	copy("$newRoot/$relative", $target) or die "Cannot copy $newRoot/$relative to $target: $!\n";
	chmod($file->{mode}, $target)       or die "Cannot chmod $target: $!\n";
	return $file->{size};
}

sub writeText($file, $text) {
	open(my $fh, '>:raw', $file) or die "Cannot write $file: $!\n";
	print {$fh} $text            or die "Cannot write $file: $!\n";
	close($fh)                   or die "Cannot write $file: $!\n";
	return;
}

sub buildDelta($baseRoot, $newRoot, $outputRoot) {
	my $baseTree  = scanTree($baseRoot);
	my $newTree   = scanTree($newRoot);
	my @vpks      = chunkedVpks($baseTree, $newTree);
	my %isVpkFile = map { $_ => 1 } grep {
		my $file = $_;
		grep { $file =~ /\A\Q$_\E_(?:dir|\d{3})\.vpk\z/ } @vpks
	} keys($baseTree->%*), keys($newTree->%*);
	my $filesRoot = "$outputRoot/files";
	my %summary   = (bytes => 0, changedPaths => [], removedPaths => [], vpks => {});

	foreach my $relative (sort grep { !$isVpkFile{$_} } keys $newTree->%*) {
		my $baseFile = $baseTree->{$relative};
		next if defined $baseFile && isSameFile($baseRoot, $newRoot, $relative, $baseFile, $newTree->{$relative});
		$summary{bytes} += copyIntoOutput($newRoot, $filesRoot, $relative, $newTree->{$relative});
		push $summary{changedPaths}->@*, $relative;
	}
	my %isRemoved = map { $_ => 1 } grep { !$isVpkFile{$_} && !exists $newTree->{$_} } keys $baseTree->%*;
	$summary{removedPaths} = [ sort grep { !$isRemoved{dirname($_)} } keys %isRemoved ];

	foreach my $stem (@vpks) {
		my $base = VpkDirectory->new(path => "$baseRoot/${stem}_dir.vpk");
		my $new  = VpkDirectory->new(path => "$newRoot/${stem}_dir.vpk");
		next if servesSameEntries($base, $new);
		my $directoryFile = "$filesRoot/${stem}_dir.vpk";
		make_path(dirname($directoryFile));
		my $result = rebaseVpk($base, $new, $directoryFile);
		verifyRebasedVpk($base, $new, VpkDirectory->new(path => $directoryFile), $result->{chunk});
		$summary{bytes} += $result->{chunkBytes} + -s $directoryFile;
		$summary{vpks}{$stem} = $result;
	}

	writeText("$outputRoot/removed.txt", join '', map { "$_\n" } $summary{removedPaths}->@*);
	writeText("$outputRoot/summary.json", JSON::PP->new->canonical->pretty->encode(\%summary));
	return \%summary;
}

sub main() {
	my $options = GetOptions(
		description => 'Compute the files that update a base TF2 server install to a newer build',
		options     => {
			'base'   => {type => 'dir', mustExist => 1, required => 1, help => 'The base install (the server folder, such as /home/tf2/server)'},
			'target' => {type => 'dir', mustExist => 1, required => 1, help => 'The newer install, of the same layout as the base'},
			'out'    => {type => 'dir', required  => 1, help     => 'Folder to write files/, removed.txt and summary.json to; must not exist yet'},
		},
		examples => [
			{
				text => 'Update the base image\'s server to a fresh steamcmd install',
				args => '--base /home/tf2/server --target /tmp/tf2-new --out /tmp/tf2-delta',
			},
		],
	);
	my ($baseRoot, $newRoot, $outputRoot) = map { s{/+\z}{}r } ($options->base, $options->target, $options->out);
	die "$outputRoot exists already\n" if -e $outputRoot;
	make_path("$outputRoot/files");

	my $summary = buildDelta($baseRoot, $newRoot, $outputRoot);
	printf "%d changed paths, %d removed paths, %d bytes in total\n", scalar $summary->{changedPaths}->@*, scalar $summary->{removedPaths}->@*, $summary->{bytes};
	foreach my $stem (sort keys $summary->{vpks}->%*) {
		my $vpk = $summary->{vpks}{$stem};
		printf "%s: %d entries in chunk %03d (%d bytes), %d entries removed\n", $stem, $vpk->{changedEntries}, $vpk->{chunk}, $vpk->{chunkBytes}, $vpk->{removedEntries};
	}
	return 0;
}

# Native try/catch is stable from Perl 5.40; the class blocks above turn the
# warning of older Perls back on.
no warnings qw(experimental::try);

try {
	exit main();
}
catch ($error) {
	print STDERR "tf2-delta.pl: $error";
	exit 1;
}

__END__

=head1 NAME

tf2-delta.pl - the files that update a base TF2 server install to a newer build

=head1 SYNOPSIS

    tf2-delta.pl --base /home/tf2/server --target /tmp/tf2-new --out /tmp/tf2-delta

=head1 DESCRIPTION

Compares two TF2 dedicated server installs of the same layout, the base and a
newer build, and writes to the folder C<--out>:

=over

=item C<files/>

The files to copy over the base, at their paths relative to the server folder:
every file and symlink that is new or differs, every folder the base lacks, and
for every VPK with chunk files in both installs whose entries changed (such as
C<tf/tf2_misc>) a rewritten directory file and one new chunk file.

=item C<removed.txt>

The paths of the base's files, symlinks and folders the newer build no longer
has, one per line; a folder is listed without the paths inside it, so remove
the paths recursively.

=item C<summary.json>

C<bytes> (the size of C<files/>), C<changedPaths>, C<removedPaths> and per VPK
the new chunk's number and size and the numbers of changed and removed
entries.

=back

The base plus C<files/>, without the paths of C<removed.txt>, serves exactly
the content of the newer build. A rewritten VPK directory lists the entries of
the newer build: an entry whose content the base has keeps the base's record,
which points into the base's unchanged chunk files; every other entry is
stored in the new chunk, numbered after the base's highest chunk. Entries the
newer build lacks are gone. The directory carries the chunk hash records
srcds reads for pure server operation (the base's for its chunks, computed
ones for the new chunk) and no signature.

VPKs without chunk files in both installs, such as the directory-only texture
and sound VPKs of the dedicated server, are compared like any other file.

Before it ends, the program checks every rewritten directory: it lists exactly
the entries of the newer build with their CRC and size, every entry in the new
chunk reads back with its CRC, and every other entry is the base's record.
Any difference ends the program with an error and exit status 1.

=head1 OPTIONS

=over

=item B<--base> DIR

The base install.

=item B<--target> DIR

The newer install, filtered like the base (for example without the maps the
base leaves out).

=item B<--out> DIR

The folder to write to. It must not exist.

=back

=cut
