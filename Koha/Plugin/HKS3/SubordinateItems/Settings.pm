package Koha::Plugin::HKS3::SubordinateItems::Settings;

use Modern::Perl;

my %orders = (
    article_order => { legacy => 1, page_asc => 1 },
    volume_order  => { legacy => 1, chronological_asc => 1 },
);

sub valid_order {
    my ($key, $value) = @_;
    return defined($value) && exists($orders{$key}) && exists($orders{$key}{$value});
}

sub load {
    my ($dbh) = @_;
    my $rows = $dbh->selectall_arrayref(q{
        SELECT plugin_key, plugin_value FROM plugin_data
        WHERE plugin_class=? AND plugin_key IN ('article_order','volume_order')
    }, undef, 'Koha::Plugin::HKS3::SubordinateItems');
    my %stored = map { @$_ } @$rows;
    return {
        map { $_ => valid_order($_, $stored{$_}) ? $stored{$_} : 'legacy' } keys %orders
    };
}

1;
