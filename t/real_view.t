use Modern::Perl;
use Cwd qw(abs_path);
use FindBin qw($Bin);
use lib abs_path("$Bin/..");
use Test::More;
BEGIN { plan skip_all=>'set SUBORDINATE_TEST_KOHA=1 only in local KTD' unless $ENV{SUBORDINATE_TEST_KOHA} }
use Time::HiRes qw(time);
use C4::Context;
use Koha::Plugin::HKS3::SubordinateItems::Records;
my $dbh=C4::Context->dbh;
die 'local KTD only' unless $dbh->selectrow_array('SELECT DATABASE()') eq 'koha_kohadev';
$dbh->do('SET SESSION max_statement_time=15');
$dbh->do('SET TRANSACTION READ ONLY');
$dbh->begin_work;
END {eval {$dbh->rollback} if $dbh && !$dbh->{AutoCommit}}
my ($id)=$dbh->selectrow_array(q{
    SELECT biblionumber FROM nm2db_v_record WHERE record_type='biblio'
    AND tag='001' AND value='239335-fwchcs' LIMIT 1
});
plan skip_all=>'reference parent absent in this KTD' unless $id;
my $start=time;
my $r=Koha::Plugin::HKS3::SubordinateItems::Records::page($dbh,biblionumber=>$id,subtype=>'articles',length=>10);
ok($r,'queries the real nm2db view against the existing KTD catalog');
cmp_ok(@{$r->{rows}},'<=',10,'real-view page respects the limit');
my $total=$r->{counts}{articles}+$r->{counts}{volumes};
cmp_ok($total,'>',0,'existing normalized links found');
diag(sprintf('Real KTD nm2db view: parent %d, %d linked records, %.3fs (read-only)',$id,$total,time-$start));
$dbh->rollback;
done_testing();
