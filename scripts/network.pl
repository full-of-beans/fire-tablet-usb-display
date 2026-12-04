#!/usr/bin/perl
use strict;
use warnings;

my $operation = shift @ARGV // '';
my $target = address('192.168.42.0');
my $target_mask = mask(24);

sub mask {
    my ($bits) = @_;
    return $bits ? (0xffffffff << (32 - $bits)) & 0xffffffff : 0;
}

sub address {
    my ($text) = @_;
    my @octets = split /\./, $text, -1;
    die "Unrecognized IPv4 address.\n" unless @octets == 4
        && !grep { !/\A[0-9]{1,3}\z/ || $_ > 255 } @octets;
    return unpack 'N', pack 'C4', @octets;
}

sub check_overlap {
    my ($network, $netmask) = @_;
    my $shared = $target_mask & $netmask;
    if (($network & $shared) == ($target & $shared)) {
        print STDERR "An IPv4 route or interface overlaps 192.168.42.0/24.\n";
        exit 1;
    }
}

if ($operation eq 'interfaces') {
    while (<STDIN>) {
        next unless /^\s+inet\s/;
        /^\s+inet\s+(\S+)\s+netmask\s+0x([0-9a-f]{1,8})\b/i
            or die "Unrecognized ifconfig IPv4 format.\n";
        check_overlap(address($1), hex($2));
    }
    exit 0;
}

die "Unknown network operation.\n" unless $operation eq 'routes' || $operation eq 'defaults';
my $interface_column;
my @defaults;
while (<STDIN>) {
    my @fields = split;
    next unless @fields;
    if ($fields[0] eq 'Destination') {
        ($interface_column) = grep { $fields[$_] eq 'Netif' } 0 .. $#fields;
        die "Missing Netif column in IPv4 routes.\n" unless defined $interface_column;
        next;
    }
    next unless defined $interface_column;
    my ($destination, $gateway, $flags) = @fields;
    if ($destination =~ /\A(?:default|0(?:\.0\.0\.0)?\/0)\z/) {
        my $interface = $fields[$interface_column] // die "Missing default route interface.\n";
        push @defaults, "$gateway $flags $interface";
        next;
    }
    next if $operation eq 'defaults';
    # Darwin abbreviates whole-octet routes (192.168.42) and prints prefixes
    # for other masks, including VPN split defaults such as 128.0/1.
    $destination =~ /\A([0-9]+(?:\.[0-9]+){0,3})(?:\/([0-9]{1,2}))?\z/
        or die "Unrecognized IPv4 route format.\n";
    my ($network, $bits) = ($1, $2);
    my @octets = split /\./, $network;
    $bits = @octets * 8 unless defined $bits;
    die "Unrecognized IPv4 prefix.\n" if $bits > 32;
    push @octets, (0) x (4 - @octets);
    check_overlap(address(join '.', @octets), mask($bits));
}
die "Missing IPv4 routing table.\n" unless defined $interface_column;
print "$_\n" for sort @defaults;
