package Koha::Plugin::HKS3::SubordinateItems::SubordinateItemsController;

use Mojo::Base 'Mojolicious::Controller';
use utf8;

use C4::Context;
use C4::Biblio qw(GetXmlBiblio);
use C4::XSLT qw(buildKohaItemsNamespace);

use Koha::Biblios;
use Koha::Items;
use Mojo::JSON qw(decode_json encode_json);
use Koha::Plugin::HKS3::SubordinateItems::Records;
use Koha::Plugin::HKS3::SubordinateItems::Settings;

my $translate = {
    'de-DE' => 
        {dt      => 'https://cdn.datatables.net/plug-ins/1.10.21/i18n/German.json',
         columns => ['Daten', 'Band', 'Jahr', 'Cover', 'Signatur'],
         label   => 'Bände',
        },
    'si-SI' => 
        {dt      => 'https://cdn.datatables.net/plug-ins/1.10.21/i18n/Slovenian.json',
        }
};

sub get {
    my $c = shift->openapi->valid_input or return;
    my $biblionumber = $c->validation->param('biblionumber');
    my $type  = $c->validation->param('type');
    my $lang_query  = $c->validation->param('lang');
    my $subtype = $c->validation->param('subtype') // 'volumes';
    my %args = (biblionumber=>$biblionumber,subtype=>$subtype);
    $args{$_} = $c->validation->param($_) for qw(start length search sort direction counts_only);
    my $dbh = C4::Context->dbh;
    if (!$args{counts_only} && ($args{sort} // 'default') eq 'default') {
        my $settings = Koha::Plugin::HKS3::SubordinateItems::Settings::load($dbh);
        $args{default_order} = $settings->{$subtype eq 'articles' ? 'article_order' : 'volume_order'};
    }
    my $page = Koha::Plugin::HKS3::SubordinateItems::Records::page($dbh, %args);
    return $c->render(status=>404,openapi=>{error=>'Record or control number not found'}) unless $page;

    my $xsl;
    my $htdocs;
    if ($type eq 'intranet') {
        $xsl = 'MARC21slim2intranetResults.xsl';
        $htdocs = C4::Context->config('intrahtdocs');
    } else {
        $xsl = 'MARC21slim2OPACResults.xsl';
        $htdocs = C4::Context->config('opachtdocs');
    }

    my ($theme, $lang) = C4::Templates::themelanguage($htdocs, $xsl, $type);
    $lang = $lang_query if $lang_query && $lang_query =~ /\A[a-z]{2,3}(?:-[A-Za-z0-9]{2,8})*\z/;
    my $display_lang = $lang;
    $lang = 'en' unless -r "$htdocs/$theme/$lang/xslt/$xsl";
    $xsl = "$htdocs/$theme/$lang/xslt/$xsl";
    my $de = $display_lang eq 'de-DE';
    my $labels = {volumes=>$de ? 'Bände' : 'Volumes',articles=>$de ? 'Artikel' : 'Articles'};
    my $columns = $translate->{$display_lang}->{columns} // ['Data','Volume','Year','Cover','Call number'];
    my $draw = $c->validation->param('draw') // 0;
    if ($args{counts_only}) {
        return $c->render(status=>200,openapi=>{counts=>$page->{counts},labels=>$labels,
            title=>$columns,datatable_lang=>$translate->{$display_lang}->{dt} // q{},data=>[],draw=>0+$draw});
    }

    my $sysxml = @{$page->{rows}} ? C4::XSLT::get_xslt_sysprefs() : q{};
    my $data = [];
    foreach my $item (@{$page->{rows}}) {
        my $xml = $item->{metadata};
        die 'Missing MARCXML for subordinate record' unless defined $xml;
        my $itemsxml = buildKohaItemsNamespace($item->{biblionumber});
        $xml =~ s{</record>}{$itemsxml$sysxml</record>};
        my $isbn = C4::Koha::GetNormalizedISBN($item->{isbn});
        my $cr = C4::XSLT::engine->transform($xml, $xsl);
        my $row = [$cr,$item->{volume} || $item->{part} || q{}];
        push @$row, $item->{pub_date},($isbn ? image_link($isbn,'',$item->{biblionumber}) : q{}),$item->{item}
            if $subtype eq 'volumes';
        push @$data,$row;
    }

    return $c->render( status => 200, openapi => {
        count => $page->{recordsTotal},
        recordsTotal => $page->{recordsTotal},
        recordsFiltered => $page->{recordsFiltered},
        draw => 0+$draw,
        data => $data,
        datatable_lang => $translate->{$display_lang}->{dt} // q{},
        lang => $display_lang,
        title => $columns,
        label => $labels->{$subtype},
    } );
}


sub bytitle {
    my $c = shift->openapi->valid_input or return;
    my $title = $c->validation->param('title');
    # ignore leader, for "Aufsatz"
    my $ignore_leader = $c->validation->param('ignoreleader') ? $c->validation->param('ignoreleader') : 0;
    my $dbh = C4::Context->dbh;

    my $sql= <<'SQL';
select 
    ExtractValue(metadata,'//controlfield[@tag="001"]') AS control,         
    b.title, 
    b.biblionumber,
    isbn, 
    issn
from biblio b join biblioitems bi              
  on b.biblionumber = bi.biblionumber      
join biblio_metadata bm       
  on bi.biblionumber = bm.biblionumber 
where b.title like ?
SQL

    if ($ignore_leader != 1) {
    my $leader_sql= <<'SQL'; 
and
( 
    (substring(ExtractValue(metadata,'//leader'), 8, 1) = 'm' and substring(ExtractValue(metadata,'//leader'), 20, 1) = 'a')  
   or 
    substring(ExtractValue(metadata,'//leader'), 8, 1) = 's'
)
SQL
    $sql .= $leader_sql;
    }

    # implement ordering
    my $queryitem = $dbh->prepare($sql);
    $queryitem->execute($title .'%');
    my $items = $queryitem->fetchall_arrayref({});

    return 0 unless scalar(@$items) > 0;

    my $type = 'intranet';
    my $xsl = 'MARC21slim2intranetResults.xsl';
    my $htdocs = C4::Context->config('intrahtdocs');

    my ($theme, $lang) = C4::Templates::themelanguage($htdocs, $xsl, $type);
    $lang = 'en';

    $xsl = "$htdocs/$theme/$lang/xslt/$xsl";

    my $i = 0;
    my $data = [];
    foreach my $item (@$items) {
        $i++;
        my $xml = GetXmlBiblio($item->{biblionumber});
        my $cr = C4::XSLT::engine->transform($xml, $xsl);
        my $select = sprintf('<input type="radio" id="%s" name="parent_radio" value="%s" title="%s">', 
                            $item->{control}, $item->{control}, $item->{title});
        push(@$data, [$select, $item->{title}, $cr, $item->{biblionumber}, $item->{control}, $item->{isbn}, $item->{issn}]);
    }

    return $c->render( status => 200, openapi => 
        { 
            count => $i,
            data => $data,
        } );
}


sub image_link {
    my $isbn = shift;
    my $title = shift;
    my $link = '<div></div>';
    my $index = shift;

    if ( C4::Context->preference('OPACAmazonCoverImages') ) {
        my $amazon_link = '<a href="http://www.amazon%s/gp/reader/%s%s';
        if (C4::Context->preference('OPACURLOpenInNewWindow')) {
            $amazon_link .= '#reader-link" target="_blank" rel="noreferrer">'
        } else {
            $amazon_link .= '">'
        }

        my $cover_html = <<"HTML";
<div class='bookcoverimg' id='amazon-bookcoverimg-$index'>
      <a href='https://images-na.ssl-images-amazon.com/images/P/$isbn.01.LZZZZZZZ.jpg' title='Amazon cover image'>
      <img src='https://images-na.ssl-images-amazon.com/images/P/$isbn.01.MZZZZZZZ.jpg' alt='Amazon cover image' 
          data-link='http://www.amazon.com/gp/reader/$isbn#reader-link'/>
      </a>


      <div class='hint'>Image from Amazon.com</div>
</div>
HTML

        $link = $cover_html;
    }

    if ( C4::Context->preference('GoogleJackets') ) {
        $link .= sprintf('<div title="%s" class="%s" id="gbs-thumbnail-preview"></div>', $isbn,$isbn);
        $link .= sprintf('<div class="google-books-preview">
<img border="0" src="https://books.google.com/books/content?vid=ISBN%s&printsec=frontcover&img=1&zoom=1"/></div>', $isbn);
    }

    return $link;
}      

1;

__END__
    select * from ( SELECT biblionumber,
    ExtractValue(metadata,'//datafield[@tag="773"]/subfield[@code="w"]') AS ITEM FROM biblio_metadata ) rel
    where item like ?

