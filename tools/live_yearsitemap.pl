#!/usr/bin/env perl
# LIVE check (network): can every year-end list be found from Pitchfork's December
# sitemap alone? For each year it fetches sitemap-<year>-12.xml, picks the list's address
# by its page name, fetches that page and runs the plugin's real _parseYear on it.
# Not part of the offline t_*.pl suites: it talks to pitchfork.com.
#
# Run from the repo root:  perl tools/live_yearsitemap.pl [first_year [last_year]]
use strict; use warnings;
binmode(STDOUT, ':encoding(UTF-8)');

BEGIN {
    $INC{'Slim/Networking/SimpleAsyncHTTP.pm'} = $INC{'Slim/Utils/Log.pm'}
        = $INC{'JSON/XS/VersionOneAndTwo.pm'} = $INC{'Plugins/PitchforkReviews/DB.pm'} = __FILE__;
}
{
    package Plugins::PitchforkReviews::DB; sub AUTOLOAD {}
    package Slim::Networking::SimpleAsyncHTTP; sub new { bless {}, shift } sub get {}
    package Slim::Utils::Log; use Exporter 'import'; our @EXPORT = qw(logger);
                              sub logger { bless {}, 'T::Log' }
    package T::Log; our $AUTOLOAD; sub AUTOLOAD {}
    package JSON::XS::VersionOneAndTwo; use Exporter 'import'; our @EXPORT = qw(from_json to_json);
                              use JSON::PP (); sub from_json { JSON::PP::decode_json($_[0]) }
                              sub to_json { JSON::PP::encode_json($_[0]) }
}
my $API = $ENV{PFR_API} || 'PitchforkReviews/API.pm';
$INC{'Plugins/PitchforkReviews/API.pm'} = $API;
do($API =~ m{^/} ? $API : "./$API") or die "can't load $API: " . ($@ || $!);
my $NS = 'Plugins::PitchforkReviews::API';

# The reader under test: the plugin's own once it exists, else this prototype (the same
# rule: the LAST PATH SEGMENT must be the list's page name exactly, so the genre lists
# "best-rap-albums-2025" and "...-so-far" pages never match).
# The BACKUP address for a year (tried when the sitemap names none): the plugin's own once
# it exists, else this prototype of the same per-era rule. Its address must be the one the
# sitemap gives, or it is not a backup for that year.
my $guess = $NS->can('_yearGuessUrl') || sub {
    my ($y) = @_;
    my %slug = (2016 => '9980-the-50-best-albums-of-2016', 2017 => 'the-50-best-albums-of-2017',
                2018 => 'the-50-best-albums-of-2018');
    return "https://pitchfork.com/features/lists-and-guides/$slug{$y}/" if $slug{$y};
    return "https://pitchfork.com/features/lists-and-guides/best-albums-$y/" if $y <= 2025;
    return "https://pitchfork.com/story/best-albums-$y/";
};

my $link = $NS->can('_yearSitemapLink') || sub {
    my ($xml, $y) = @_;
    while (($xml // '') =~ m{<loc>\s*(https://pitchfork\.com/[^<\s]*?)\s*</loc>}g) {
        my $u = $1;
        my ($seg) = $u =~ m{/([^/?#]+)/?$} or next;
        return $u if $seg =~ /^(?:best-albums-$y|(?:\d+-)?the-50-best-albums-of-$y)$/;
    }
    return undef;
};

sub fetch {
    my ($url) = @_;
    my $ua = $NS->can('UA') ? $NS->UA : 'Mozilla/5.0';
    open my $fh, '-|', 'curl', '-s', '-L', '-A', $ua, '-w', '\n%{http_code}', $url or die "curl: $!";
    local $/; my $body = <$fh>; close $fh;
    $body =~ s/\n(\d{3})\z// or return (0, '');
    return ($1, $body);
}

my ($from, $to) = (@ARGV ? $ARGV[0] : 2016, @ARGV > 1 ? $ARGV[1] : (localtime)[5] + 1900);
my ($pass, $fail) = (0, 0);
for my $y ($from .. $to) {
    # The plugin's own sitemap address, so the check reads what the plugin reads.
    my $map = sprintf(($NS->can('YEAR_SITEMAP') ? $NS->YEAR_SITEMAP : 'https://pitchfork.com/sitemap-%d-12.xml'), $y);
    my ($mc, $xml) = fetch($map);
    my $at = $mc == 200 ? $link->($xml, $y) : undef;
    if (!$at && $y >= (localtime)[5] + 1900) {     # this year's list may simply not be out yet
        printf "--   %d  not published yet (sitemap %s)\n", $y, $mc; next;
    }
    unless ($at) { printf "FAIL %d  sitemap %s, no list address\n", $y, $mc; $fail++; next; }
    my ($pc, $page) = fetch($at);
    my $items = $pc == 200 ? (eval { $NS->can('_parseYear')->($page, $y, $at) } || []) : [];
    my $n = scalar @$items;
    my $g = $guess->($y);
    my $ok = $n == 50 && $g eq $at;
    $ok ? $pass++ : $fail++;
    printf "%s %d  %3d entries  %s%s\n", ($ok ? 'ok  ' : 'FAIL'), $y, $n, $at,
        ($g eq $at ? '  (backup address: same)' : "  BACKUP ADDRESS DIFFERS: $g");
}
printf "\n%d years found and parsed, %d failed\n", $pass, $fail;
exit($fail ? 1 : 0);
