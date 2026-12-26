#!/usr/bin/env perl
# Per-file line coverage from an lcov file, RTL only. Lists the missed lines.
use strict; use warnings;
my ($file, %hit, %all, %miss);
while (<>) {
    if (/^SF:(.*)/) { $file = $1; $file =~ s{.*(rtl/)}{$1}; }
    elsif (/^DA:(\d+),(\d+)/) {
        my ($line, $count) = ($1, $2);
        next unless $file =~ m{^rtl/};
        $all{$file}{$line} = 1; $hit{$file}{$line} = 1 if $count > 0;
    }
}
my ($h, $t) = (0, 0);
for my $f (sort keys %all) {
    my @l = sort { $a <=> $b } keys %{$all{$f}};
    my @m = grep { !$hit{$f}{$_} } @l;
    $h += @l - @m; $t += @l;
    printf "%-32s %5.1f%%%s\n", $f, 100 * (@l - @m) / @l, @m ? "   missed: " . join(',', @m[0 .. ($#m > 11 ? 11 : $#m)]) : '';
}
printf "%-32s %5.1f%%  (%d of %d lines)\n", 'TOTAL', 100 * $h / $t, $h, $t;
