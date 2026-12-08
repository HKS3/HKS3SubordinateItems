use Modern::Perl;
use utf8;
use Cwd qw(abs_path);
use FindBin qw($Bin);
use lib abs_path("$Bin/..");
use Test::More;
BEGIN { plan skip_all=>'set SUBORDINATE_TEST_KOHA=1 only in local KTD' unless $ENV{SUBORDINATE_TEST_KOHA} }
use Test::MockModule;
use Test::Mojo;
use Mojolicious;
use JSON qw(decode_json);
use Time::HiRes qw(time);
use C4::Context;
use MARC::Record;
use MARC::File::XML;
use Koha::Plugin::HKS3::SubordinateItems::Records;
use Koha::Plugin::HKS3::SubordinateItems::SubordinateItemsController;

my $dbh=C4::Context->dbh;
die 'local KTD only' unless $dbh->selectrow_array('SELECT DATABASE()') eq 'koha_kohadev';
my $plugins=Test::MockModule->new('Koha::Plugins');
$plugins->mock('call',sub{return ()});
$plugins->mock('get_enabled_plugins',sub{return ()});
my @tables=qw(biblio biblioitems biblio_metadata items nm2db_records nm2db_fields nm2db_subfields plugin_data);
my @created;
END { if ($dbh) { $dbh->do("DROP TEMPORARY TABLE IF EXISTS $_") for reverse @created } }
for my $table (@tables) {
    my (undef,$ddl)=$dbh->selectrow_array("SHOW CREATE TABLE $table");
    $ddl =~ s/^CREATE TABLE/CREATE TEMPORARY TABLE/;
    $ddl =~ s/^\s*(?:CONSTRAINT|FULLTEXT KEY) .*\n//mg;
    $ddl =~ s/,\n\)/\n)/;
    $dbh->do($ddl);
    push @created,$table;
}
$dbh->do(q{CREATE TEMPORARY TABLE nm2db_v_record (
    record_id INT,record_type VARCHAR(10),biblionumber INT,field_id INT,tag VARCHAR(6),
    code CHAR(1),value TEXT,field_seq INT,subfield_seq INT,ind1 CHAR(1),ind2 CHAR(1),
    KEY bib_tag(biblionumber,tag),KEY value_lookup(value(191)),KEY field_lookup(field_id))});
push @created,'nm2db_v_record';
my %data;
my ($field,$subfield)=(10000000,10000000);
sub normalized {
    my ($id,$tag,$value,$code,$seq,$ind2,$same_field)=@_;
    my $fid=$same_field // ++$field;
    push @{$data{view}},[$id,'biblio',$id,$fid,$tag,$code,$value,$seq,1,' ',$ind2//' '];
    push @{$data{fields}},[$fid,$id,$tag,' ',$ind2//' ',$seq] unless $same_field;
    push @{$data{subfields}},[++$subfield,$fid,$code,$value,1];
    return $fid;
}
my $host=1000000;
for my $id ($host,$host+6000) {
    push @{$data{biblios}},[$id,'Host','', '2026-01-01'];
    normalized($id,'001',$id==$host?'TEST-HOST':'EMPTY-HOST',q{},1);
    my $r=MARC::Record->new;
    $r->append_fields(MARC::Field->new('001',$id==$host?'TEST-HOST':'EMPTY-HOST'));
    push @{$data{metadata}},[$id,'marcxml','MARC21',MARC::File::XML::record($r)];
}
push @{$data{biblios}},[$host+6001,'No control number','', '2026-01-01'];
for my $i (1..4133) {
    my $id=$host+$i;
    my $article=$i<=4100;
    my $title=sprintf('%s %05d',$article?'Article':'Volume',$i);
    my $leader=$article?($i==2?'00000nab a2200000   4500':'00000naa a2200000   4500'):'00000nam a2200000   4500';
    my $volume=sprintf('%05d',$i);
    push @{$data{biblios}},[$id,$title,'Author', '2026-01-01'];
    push @{$data{biblioitems}},[$id,$id,'BK'];
    push @{$data{items}},[$id,$id,$id,'CPL','CPL','BK',sprintf('Signature %05d',$i),1];
    push @{$data{records}},[$id,'biblio',$id];
    normalized($id,'leader',$leader,q{},0);
    if ($i==4101) {
        normalized($id,'260','[1979]','c',2);
    } else {
        normalized($id,'264',($i>=4102 && $i<=4106 ? '1985' : '2026'),'c',2,'1');
    }
    normalized($id,'264','2099','c',3,'4') if $i==3;
    my $link=normalized($id,$article?'773':'830','TEST-HOST','w',4);
    normalized($id,$article?'773':'830',($i==3 ? '00010–20' : $volume),$article?'g':'v',4,undef,$link);
    normalized($id,'773','7<110','q',4,undef,$link) if $i==1;
    normalized($id,'300','S. 2-9','a',6) if $i==2;
    normalized($id,'300','400 Seiten','a',6) if $i==4;
    my %parts = (4102=>'002. 10',4103=>'002.2',4104=>'10',4105=>'2',4106=>'1');
    normalized($id,'245',$parts{$i},'n',3) if exists $parts{$i};
    if ($i==1) {
        my $extra=normalized($id,'830','TEST-HOST','w',5);
        normalized($id,'830','Wrong alternate volume','v',5,undef,$extra);
    }
    my $r=MARC::Record->new;
    $r->leader($leader);
    $r->append_fields(MARC::Field->new('001',"TEST-$i"),MARC::Field->new('245','0','0',a=>$title),
        MARC::Field->new('264',' ','1',c=>'2026'),MARC::Field->new('942',' ',' ',c=>'BK'));
    push @{$data{metadata}},[$id,'marcxml','MARC21',MARC::File::XML::record($r)];
}
sub insert_rows {
    my ($table,$columns,$rows)=@_;
    my $width=@{$rows->[0]};
    for (my $offset=0;$offset<@$rows;$offset+=200) {
        my $last=$offset+199<$#$rows?$offset+199:$#$rows;
        my @batch=@$rows[$offset..$last];
        my $values=join(',',map {'('.join(',',('?') x $width).')'} @batch);
        $dbh->do("INSERT INTO $table ($columns) VALUES $values",undef,map {@$_} @batch);
    }
}
insert_rows('biblio','biblionumber,title,author,datecreated',$data{biblios});
insert_rows('biblioitems','biblioitemnumber,biblionumber,itemtype',$data{biblioitems});
insert_rows('items','itemnumber,biblionumber,biblioitemnumber,homebranch,holdingbranch,itype,itemcallnumber,notforloan',$data{items});
insert_rows('biblio_metadata','biblionumber,format,`schema`,metadata',$data{metadata});
insert_rows('nm2db_records','id,type,biblionumber',$data{records});
insert_rows('nm2db_fields','id,record_id,tag,indicator1,indicator2,sequence',$data{fields});
insert_rows('nm2db_subfields','id,field_id,code,value,sequence',$data{subfields});
insert_rows('nm2db_v_record','record_id,record_type,biblionumber,field_id,tag,code,value,field_seq,subfield_seq,ind1,ind2',$data{view});
my $queries=0;
$dbh->{Callbacks}={prepare=>sub {$queries++;return}};
my $fetch=\&Koha::Plugin::HKS3::SubordinateItems::Records::page;
my $began=time;
my $counts=$fetch->($dbh,biblionumber=>$host,counts_only=>1);
is_deeply($counts->{counts},{articles=>4100,volumes=>33},'counts separate types and deduplicate repeated links');
my $before=$queries;
my $page=$fetch->($dbh,biblionumber=>$host,subtype=>'articles');
my $provider_time=time-$began;
is($page->{recordsTotal},4100,'all articles counted');
is(scalar @{$page->{rows}},50,'default page is limited to 50');
cmp_ok($queries-$before,'<=',25,'data-provider queries are batched, not per record');
is($page->{rows}[0]{biblionumber},$host+4100,'default sorting applies before paging');
my $next=$fetch->($dbh,biblionumber=>$host,subtype=>'articles',start=>50,length=>50);
my %first=map {$_->{biblionumber}=>1} @{$page->{rows}};
ok(!grep($first{$_->{biblionumber}},@{$next->{rows}}),'pages do not overlap');
my $search=$fetch->($dbh,biblionumber=>$host,subtype=>'articles',search=>'Article 00003');
is($search->{recordsFiltered},1,'search applies to all records, not only the first page');
is($search->{rows}[0]{pub_date},'2026','copyright dates do not replace publication dates');
is($fetch->($dbh,biblionumber=>$host,subtype=>'articles',search=>'Signature 00003')->{recordsFiltered},1,'global call-number search');
is($fetch->($dbh,biblionumber=>$host,subtype=>'articles',search=>'%')->{recordsFiltered},0,'search is literal, not SQL wildcard matching');
my $single=$fetch->($dbh,biblionumber=>$host,subtype=>'articles',search=>'Article 00001');
is($single->{rows}[0]{volume},'00001','volume is paired with the selected link field');
my $page_order = $fetch->($dbh,biblionumber=>$host,subtype=>'articles',default_order=>'page_asc',length=>4);
is_deeply([map {$_->{biblionumber}-$host} @{$page_order->{rows}}],[2,3,1,4],
    'a and b sort together by page from 300$a, 773$g or 773$q, with missing pages last');
my $volume_order = $fetch->($dbh,biblionumber=>$host,subtype=>'volumes',default_order=>'chronological_asc',length=>6);
is_deeply([map {$_->{biblionumber}-$host} @{$volume_order->{rows}}],[4101,4106,4105,4103,4102,4104],
    'older imprints and numeric volumes and parts are sorted before paging');
my $ascending=$fetch->($dbh,biblionumber=>$host,subtype=>'articles',sort=>'title',direction=>'asc',length=>2);
is($ascending->{rows}[0]{biblionumber},$host+1,'global ascending title order');
is(scalar @{$fetch->($dbh,biblionumber=>$host,subtype=>'articles',length=>99999)->{rows}},100,'defensive page-size cap');
is(scalar @{$fetch->($dbh,biblionumber=>$host,subtype=>'articles',start=>99999)->{rows}},0,'out-of-range page is empty');
is($fetch->($dbh,biblionumber=>$host+6000)->{recordsTotal},0,'existing unlinked host is empty');
ok(!defined $fetch->($dbh,biblionumber=>42),'missing control number does not search for an empty value');
is($fetch->($dbh,biblionumber=>$host+6001)->{recordsTotal},0,'existing record without 001 is quietly empty');

open my $spec_file,'<',"$Bin/../Koha/Plugin/HKS3/SubordinateItems/openapi.json" or die $!;
my $paths=decode_json(do {local $/;<$spec_file>});
my $get=$paths->{'/biblionumber'}{get};
delete $get->{'x-mojo-to'};
my $app=Mojolicious->new;
$app->log->level('error');
$app->routes->get('/biblionumber')->to(cb=>sub {
    Koha::Plugin::HKS3::SubordinateItems::SubordinateItemsController::get($_[0]);
})->name('SubordinateItems');
$app->plugin(OpenAPI=>{spec=>{swagger=>'2.0',info=>{title=>'Local test',version=>'1'},paths=>{'/biblionumber'=>{get=>$get}}}});
my $t=Test::Mojo->new($app);
my $namespace_calls=0;
my $controller=Test::MockModule->new('Koha::Plugin::HKS3::SubordinateItems::SubordinateItemsController');
my $original_namespace=C4::XSLT->can('buildKohaItemsNamespace');
$controller->mock('buildKohaItemsNamespace',sub {$namespace_calls++;return $original_namespace->(@_)});
my $url="/biblionumber?type=intranet&lang=en&biblionumber=$host";
$t->get_ok("$url&counts_only=1")->status_is(200)->json_is('/counts/articles',4100);
diag($t->tx->res->body) if $t->tx->res->code != 200;
is($namespace_calls,0,'counts do not build item XML or render records');
my $german=$url;
$german =~ s/lang=en/lang=de-DE/;
$t->get_ok("$german&counts_only=1")->status_is(200)->json_is('/labels/volumes','Bände');
$began=time;
$t->get_ok("$url&subtype=articles&length=50&draw=7")->status_is(200)
    ->json_is('/recordsTotal',4100)->json_is('/draw',7);
my $render_time=time-$began;
diag($t->tx->res->body) if $t->tx->res->code != 200;
is(scalar @{$t->tx->res->json->{data}},50,'real API renders exactly 50 records');
is($namespace_calls,50,'only the current page builds item namespaces');
is(scalar @{$t->tx->res->json->{data}[0]},2,'article rows match the two frontend columns');
like($t->tx->res->json->{data}[0][0],qr/Article 04100/,'real Koha XSLT renders the correct page');
$dbh->do(q{INSERT INTO plugin_data (plugin_class,plugin_key,plugin_value) VALUES
    ('Koha::Plugin::HKS3::SubordinateItems','article_order','page_asc'),
    ('Koha::Plugin::HKS3::SubordinateItems','volume_order','chronological_asc')});
$t->get_ok("$url&subtype=articles&length=1")->status_is(200);
like($t->tx->res->json->{data}[0][0],qr/Article 00002/,'API uses the instance configuration');
$t->get_ok("$url&subtype=articles&sort=title&direction=asc&length=1")->status_is(200);
like($t->tx->res->json->{data}[0][0],qr/Article 00001/,'explicit column sorting takes precedence over the configured default');
$t->get_ok("$german&subtype=articles&start=1&length=1")->status_is(200);
like($t->tx->res->json->{data}[0][0],qr/Article 00003/,'the configured order is applied before the next page');
$t->get_ok("$url&subtype=volumes&length=10")->status_is(200)->json_is('/recordsTotal',33);
is(scalar @{$t->tx->res->json->{data}[0]},5,'volume rows retain all five columns');
$t->get_ok("$url&length=1000")->status_is(400);
$t->get_ok("$url&start=-1")->status_is(400);
$t->get_ok("$url&sort=title%20DESC%3B")->status_is(400);
$t->get_ok("$url&lang=..%2F..%2Ftmp")->status_is(400);
$t->get_ok("$url&draw=%3Cscript%3E")->status_is(400);
diag(sprintf('Synthetic KTD fixture: 4100 articles + 33 volumes; count + page-provider %.3fs; full 50-row API/XSLT %.3fs',$provider_time,$render_time));
if (my $legacy=$ENV{SUBORDINATE_LEGACY_CONTROLLER}) {
    local $ENV{MOJO_INACTIVITY_TIMEOUT}=300;
    local $ENV{MOJO_KEEP_ALIVE_TIMEOUT}=300;
    open my $old,'<',$legacy or die $!;
    my $code=do {local $/;<$old>};
    $code =~ s/\Apackage [^;]+;/package Koha::Plugin::HKS3::SubordinateItems::LegacyController;/ or die 'unexpected legacy controller';
    eval $code; die $@ if $@;
    my $old_app=Mojolicious->new;
    $old_app->log->level('error');
    my $old_get=Koha::Plugin::HKS3::SubordinateItems::LegacyController->can('get');
    $old_app->routes->get('/biblionumber')->to(cb=>sub {$old_get->($_[0])})->name('SubordinateItems');
    open my $fresh,'<',"$Bin/../Koha/Plugin/HKS3/SubordinateItems/openapi.json" or die $!;
    my $old_spec=decode_json(do {local $/;<$fresh>})->{'/biblionumber'}{get};
    delete $old_spec->{'x-mojo-to'};
    $old_spec->{responses}{200}{schema}={type=>'object'};
    $old_app->plugin(OpenAPI=>{spec=>{swagger=>'2.0',info=>{title=>'Legacy benchmark',version=>'1'},paths=>{'/biblionumber'=>{get=>$old_spec}}}});
    my $old_test=Test::Mojo->new($old_app);
    $old_test->ua->inactivity_timeout(300)->request_timeout(300);
    $old_test->ua->max_response_size(100*1024*1024);
    $began=time;
    $old_test->get_ok("$url&subtype=articles")->status_is(200);
    my $legacy_time=time-$began;
    my $old_json=$old_test->tx->res->json // {data=>[]};
    is(scalar @{$old_json->{data}},4101,'legacy benchmark renders the entire list including its duplicate');
    cmp_ok($legacy_time,'>',$render_time,'paged rendering is faster than the legacy full-list path');
    diag(sprintf('Same isolated KTD dataset: legacy full list %.3fs; new 50-row request %.3fs; ratio %.1fx',$legacy_time,$render_time,$legacy_time/$render_time));
}
delete $dbh->{Callbacks};
done_testing();
