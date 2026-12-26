#!/usr/bin/env perl
# Merge raw Verilator coverage files and report line and branch points per RTL
# file. A point counts as hit if any instance in any simulation reached it.
use strict; use warnings;
my %n;                                          # file -> point -> count
for my $path (@ARGV) {
    open my $fh, '<', $path or die "$path: $!";
    while (<$fh>) {
        next unless /^C '(.*)' (\d+)$/;
        my ($key, $count) = ($1, $2);
        my %k = map { split /\x02/, $_, 2 } grep { /\x02/ } split /\x01/, $key;
        next unless ($k{f} // '') =~ m{^rtl/} && ($k{t} // '') =~ /^(line|branch)$/;
        $n{$k{f}}{"$k{l}:$k{n}:" . ($k{o} // '')} += $count;
    }
    close $fh;
}
my ($h, $t) = (0, 0);
for my $f (sort keys %n) {
    my @p = sort { ($a =~ /^(\d+)/)[0] <=> ($b =~ /^(\d+)/)[0] } keys %{$n{$f}};
    my @m = grep { !$n{$f}{$_} } @p;
    $h += @p - @m; $t += @p;
    printf "%-28s %3d/%3d %5.1f%%%s\n", $f, @p - @m, scalar @p, 100 * (@p - @m) / @p,
        @m ? '  missed ' . join(', ', map { /^(\d+):\d+:(.*)/; "$1 $2" } @m) : '';
}
printf "%-28s %3d/%3d %5.1f%%\n", 'TOTAL line+branch points', $h, $t, 100 * $h / $t;
