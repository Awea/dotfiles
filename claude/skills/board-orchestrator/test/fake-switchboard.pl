#!/usr/bin/env perl
# fake-switchboard.pl: the scan requests of the switchboard service socket, for the tests.
# It listens on SWITCHBOARD_SOCKET and adds each request line to FAKE_SCAN_DIR/requests.log.
# The answer to a scan KIND is the line of FAKE_SCAN_DIR/KIND.json when that file exists,
# else the text of KIND.out and KIND.err and the code of KIND.exit (default 0) when one of
# them exists, else {"v":1,"error":"bad scan"}. The answer HANG keeps the client open for
# 20 s and sends nothing.
use strict;
use warnings;
use Encode qw(decode);
use IO::Socket::UNIX;
use JSON::PP;

my $path = $ENV{SWITCHBOARD_SOCKET} or die "no SWITCHBOARD_SOCKET\n";
my $dir = $ENV{FAKE_SCAN_DIR} or die "no FAKE_SCAN_DIR\n";
unlink $path;
my $server = IO::Socket::UNIX->new(Local => $path, Listen => 5) or die "listen: $!";
$SIG{TERM} = sub { unlink $path; exit 0 };
$SIG{PIPE} = 'IGNORE';

sub slurp {
  my ($file) = @_;
  open(my $fh, '<:raw', $file) or return undef;
  local $/;
  my $text = <$fh>;
  close $fh;
  return $text // '';
}

my $json = JSON::PP->new->utf8->canonical;
while (my $client = $server->accept) {
  my $line = <$client>;
  if (!defined $line) { close $client; next }
  open(my $log, '>>:raw', "$dir/requests.log") or die "log: $!";
  print $log $line;
  close $log;
  my $req = eval { $json->decode($line) };
  my $kind = ref $req eq 'HASH' && defined $req->{scan} ? $req->{scan} : '';
  $kind =~ s{[^a-z-]}{}g;
  my $answer = slurp("$dir/$kind.json");
  if (defined $answer) {
    chomp $answer;
  } elsif (grep { -e "$dir/$kind.$_" } qw(out err exit)) {
    my $code = slurp("$dir/$kind.exit") // 0;
    $answer = $json->encode({
      v => 1,
      exit => 0 + $code,
      out => decode('UTF-8', slurp("$dir/$kind.out") // ''),
      err => decode('UTF-8', slurp("$dir/$kind.err") // ''),
    });
  } else {
    $answer = '{"v":1,"error":"bad scan"}';
  }
  if ($answer eq 'HANG') { sleep 20; close $client; next }
  print $client "$answer\n";
  close $client;
}
