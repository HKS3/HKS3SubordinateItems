package Koha::Plugin::HKS3::SubordinateItems::Records;

use Modern::Perl;
use HTML::Entities qw(encode_entities);

sub _batches {
    my ($ids, $callback) = @_;
    for (my $offset = 0; $offset < @$ids; $offset += 500) {
        my $last = $offset + 499 < $#$ids ? $offset + 499 : $#$ids;
        my @batch = @$ids[$offset .. $last];
        $callback->(\@batch, join(',', ('?') x @batch));
    }
}

sub page {
    my ($dbh, %args) = @_;
    my ($control) = $dbh->selectrow_array(q{
        SELECT value FROM nm2db_v_record
        WHERE record_type='biblio' AND biblionumber=? AND tag='001'
        ORDER BY field_seq, subfield_seq LIMIT 1
    }, undef, $args{biblionumber});
    unless (defined $control && length $control) {
        return unless $dbh->selectrow_array('SELECT biblionumber FROM biblio WHERE biblionumber=?',undef,$args{biblionumber});
        return {counts=>{volumes=>0,articles=>0},rows=>[],recordsTotal=>0,recordsFiltered=>0};
    }

    my $links = $dbh->selectall_arrayref(q{
        SELECT n.biblionumber,n.field_id,n.tag,n.field_seq,b.title,b.subtitle,b.author
        FROM nm2db_v_record n JOIN biblio b ON b.biblionumber=n.biblionumber
        JOIN biblio_metadata m ON m.biblionumber=n.biblionumber AND m.format='marcxml' AND m.`schema`='MARC21'
        WHERE n.record_type='biblio' AND n.value=? AND n.code='w'
          AND n.tag IN ('773','830')
        ORDER BY n.tag,n.field_seq,n.subfield_seq,n.biblionumber
    }, {Slice=>{}}, $control);
    # One row per title, preferring the first 773 over the first 830 link.
    my %rows;
    for my $link (@$links) {
        $rows{$link->{biblionumber}} //= {%$link, volume=>q{}, pub_date=>q{}, item=>q{}, item_text=>q{}};
    }
    my @ids = sort {$a <=> $b} keys %rows;
    _batches(\@ids, sub {
        my ($batch, $in) = @_;
        my $condition = $args{counts_only} ? q{n.tag='leader'} : q{
            (n.tag='leader' OR (n.tag='264' AND n.code='c' AND n.ind2='1')
             OR (n.tag IN ('773','830') AND n.code IN ('v','g','q')))
        };
        my $fields = $dbh->selectall_arrayref(qq{
            SELECT n.biblionumber,n.field_id,n.tag,n.code,n.value
            FROM nm2db_v_record n
            WHERE n.record_type='biblio' AND n.biblionumber IN ($in) AND $condition
            ORDER BY n.biblionumber,n.field_seq,n.subfield_seq
        }, {Slice=>{}}, @$batch);
        for my $f (@$fields) {
            my $r = $rows{$f->{biblionumber}};
            if ($f->{tag} eq 'leader') {
                $r->{is_article} //= substr($f->{value} // q{}, 7, 1) eq 'a' ? 1 : 0;
            } elsif ($f->{tag} eq '264') {
                $r->{pub_date} = $f->{value} // q{} if !length $r->{pub_date};
            } elsif ($f->{field_id} == $r->{field_id}) {
                if (!defined($r->{volume_code}) || $f->{code} lt $r->{volume_code}) {
                    $r->{volume} = $f->{value} // q{};
                    $r->{volume_code} = $f->{code};
                }
            }
        }
    });
    my %counts = (volumes=>0, articles=>0);
    $counts{$_->{is_article} ? 'articles' : 'volumes'}++ for values %rows;
    return {counts=>\%counts, rows=>[]} if $args{counts_only};

    my $article = ($args{subtype} // 'volumes') eq 'articles';
    @ids = grep { !!$rows{$_}{is_article} == !!$article } @ids;
    # Item values are small enough to batch before global search/sorting. MARCXML
    # and expensive Koha/XSLT work are deliberately deferred until after paging.
    _batches(\@ids, sub {
        my ($batch, $in) = @_;
        my $items = $dbh->selectall_arrayref(qq{
            SELECT bi.biblionumber,bi.isbn,i.itemnumber,i.coded_location_qualifier,
                   i.itemcallnumber,i.notforloan
            FROM biblioitems bi LEFT JOIN items i ON i.biblionumber=bi.biblionumber
            WHERE bi.biblionumber IN ($in) ORDER BY bi.biblionumber,i.itemnumber
        }, {Slice=>{}}, @$batch);
        my %parts;
        for my $i (@$items) {
            my $r = $rows{$i->{biblionumber}};
            $r->{isbn} //= $i->{isbn};
            next unless defined $i->{itemnumber};
            push @{$parts{$i->{biblionumber}}}, join(' ', grep {defined && length}
                $i->{coded_location_qualifier},$i->{itemcallnumber},
                $i->{notforloan} ? '[Nicht entlehnbar]' : q{});
        }
        for my $id (keys %parts) {
            $rows{$id}{item_text} = join(' ', @{$parts{$id}});
            $rows{$id}{item} = join(' <br> ', map {encode_entities($_)} @{$parts{$id}});
        }
    });
    my $total = scalar @ids;
    my $search = lc($args{search} // q{});
    if (length $search) {
        @ids = grep {
            my $r = $rows{$_};
            index(lc(join(' ', map {$r->{$_} // q{}} qw(title subtitle author volume pub_date item_text))), $search) >= 0
        } @ids;
    }
    my %order_fields = (title=>'title',volume=>'volume',year=>'pub_date',callnumber=>'item_text');
    my $order = $order_fields{$args{sort} // q{}};
    my $direction = ($args{direction} // q{}) eq 'desc' ? -1 : 1;
    @ids = sort {
        ($order ? $direction * (lc($rows{$a}{$order} // q{}) cmp lc($rows{$b}{$order} // q{}))
            : (($rows{$b}{pub_date} cmp $rows{$a}{pub_date}) || ($rows{$b}{volume} cmp $rows{$a}{volume})))
        || $a <=> $b
    } @ids;
    my $filtered = scalar @ids;
    my $start = ($args{start} // 0) =~ /^\d+$/ ? 0 + ($args{start} // 0) : 0;
    my $length = ($args{length} // 50) =~ /^\d+$/ ? 0 + ($args{length} // 50) : 50;
    $length = 1 if $length < 1;
    $length = 100 if $length > 100;
    my @page = $start < @ids ? @ids[$start .. ($start+$length-1 < $#ids ? $start+$length-1 : $#ids)] : ();
    _batches(\@page, sub {
        my ($batch, $in) = @_;
        my $metadata = $dbh->selectall_arrayref(qq{
            SELECT biblionumber,metadata FROM biblio_metadata
            WHERE biblionumber IN ($in) AND format='marcxml' AND `schema`='MARC21'
        }, {Slice=>{}}, @$batch);
        $rows{$_->{biblionumber}}{metadata} = $_->{metadata} for @$metadata;
    });
    return {counts=>\%counts,recordsTotal=>$total,recordsFiltered=>$filtered,
        rows=>[map {$rows{$_}} @page]};
}

1;
