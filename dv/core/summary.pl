#!/usr/bin/env perl
# Summarise a lockstep regression log. Exits non-zero if any seed failed or
# if a seed exercised too little to count as a useful test.
use strict;
use warnings;

my (%sum, %min, $runs, $bad);
while (my $line = <>) {
    next unless $line =~ /^(PASS|FAIL) random (\d+) (.*)/;
    my ($res, $seed, $rest) = ($1, $2, $3);
    $runs++;
    if ($res eq 'FAIL') { $bad++; print "seed $seed failed: $rest\n"; }
    my %v = $rest =~ /(\w+)=(\d+)/g;
    for my $k (qw(instr cycles traps irqs stores)) {
        $sum{$k} += $v{$k};
        $min{$k} = $v{$k} if !defined $min{$k} || $v{$k} < $min{$k};
    }
}
die "no results found\n" unless $runs;
printf "%d seeds, %d failed\n", $runs, $bad // 0;
printf "  %-7s total %10d   lowest seed %8d\n", $_, $sum{$_}, $min{$_} for qw(instr traps irqs stores);
printf "  average CPI %.2f (includes random bus wait states)\n", $sum{cycles} / $sum{instr};
if ($min{traps} < 50 || $min{stores} < 1000) { print "weak stimulus: a seed got stuck\n"; exit 1; }
exit($bad ? 1 : 0);
