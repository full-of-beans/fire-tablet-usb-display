#!/usr/bin/perl
use strict;
use warnings;
use Fcntl qw(:flock);
use POSIX qw(WNOHANG SIGINT SIGQUIT SIGTERM SIGHUP);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);

my $operation = shift @ARGV // '';
if ($operation eq 'lock') {
    # Keep the kernel lock through exec. The bridge explicitly closes fd 9.
    $^F = 9;
    open my $lock, '+<&=9' or die "Cannot open session lock: $!\n";
    flock($lock, LOCK_EX | LOCK_NB) or die "Another session operation is running.\n";
    exec @ARGV or die "Cannot start session operation: $!\n";
}

if ($operation eq 'private') {
    my @info = lstat($ARGV[0]);
    exit !(@info && -d _ && !-l _ && $info[4] == $< && ($info[2] & 0777) == 0700);
}

if ($operation eq 'timeout') {
    my $seconds = shift @ARGV;
    my $child = fork();
    defined $child or die "Cannot fork: $!\n";
    if ($child == 0) {
        exec @ARGV or die "Cannot run command: $!\n";
    }
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + $seconds;
    while (1) {
        my $reaped = waitpid($child, WNOHANG);
        if ($reaped == $child) {
            my $status = $?;
            exit(($status & 127) ? 128 + ($status & 127) : $status >> 8);
        }
        next if $reaped < 0 && $!{EINTR};
        exit 1 if $reaped < 0;
        if (clock_gettime(CLOCK_MONOTONIC) >= $deadline) {
            kill 'KILL', $child;
            do { $reaped = waitpid($child, 0) } while $reaped < 0 && $!{EINTR};
            exit 124;
        }
        select undef, undef, undef, 0.025;
    }
}

die "Unknown runtime operation.\n" unless $operation eq 'bridge';
my ($record, $log, @command) = @ARGV;
my $request = "$record.stop";
my $stop = 0;
$SIG{HUP} = 'IGNORE';
$SIG{TERM} = sub { $stop = 1 };

sub stop_requested {
    return 1 if $stop;
    open my $file, '<', $request or return 0;
    my $token = <$file>;
    return defined($token) && $token eq "$log\n";
}

# The parent journals our PID and start time before we can invoke sudo. If it
# dies before publication, this process expires without touching the network.
my $registered;
for (1 .. 50) {
    if (open my $file, '<', $record) {
        my $pid = <$file>;
        my $name = <$file>;
        $registered = defined($pid) && $pid eq "$$\n" && defined($name) && $name eq "$log\n";
        last if $registered;
    }
    exit 0 if stop_requested();
    select undef, undef, undef, 0.1;
}
exit 1 unless $registered;
exit 0 if stop_requested();

my $child = fork();
defined $child or die "Cannot fork TetherKit: $!\n";
if ($child == 0) {
    # A noninteractive Bash background job inherits ignored SIGINT/SIGQUIT.
    for my $signal (SIGINT, SIGQUIT, SIGTERM, SIGHUP) {
        POSIX::sigaction($signal, POSIX::SigAction->new('DEFAULT'))
            or die "Cannot reset signal disposition: $!\n";
    }
    exec @command or die "Cannot run TetherKit: $!\n";
}

# Only this parent reaps the sudo child. Its PID cannot be reused before then.
my $sent = 0;
while (1) {
    my $reaped = waitpid($child, WNOHANG);
    exit 0 if $reaped == $child;
    next if $reaped < 0 && $!{EINTR};
    die "Cannot wait for TetherKit: $!\n" if $reaped < 0;
    if (!$sent && stop_requested()) {
        # sudo forwards a user-generated SIGINT to its foreground command.
        $sent = 1;
        kill 'INT', $child or warn "Cannot send SIGINT to sudo: $!\n";
    }
    select undef, undef, undef, 0.1;
}
