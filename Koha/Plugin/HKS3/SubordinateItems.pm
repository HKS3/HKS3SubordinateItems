package Koha::Plugin::HKS3::SubordinateItems;

use Modern::Perl;

use base qw(Koha::Plugins::Base);
use Koha::Plugins::Tab;
use C4::Biblio;
use Koha::Biblios;
use Koha::Items;
use Cwd qw(abs_path);

use Mojo::JSON qw(decode_json);;

use Koha::Database;
use Koha::Plugin::HKS3::SubordinateItems::Settings;
use Koha::Token;

our $VERSION = "1.0.0";

# thanks to https://git.biblibre.com/biblibre/koha-plugin-intranet-detail-hook/src/branch/master/Koha/Plugin/Com/BibLibre/IntranetDetailHook.pm
# thanks to https://github.com/bywatersolutions/dev-koha-plugin-kitchen-sink

our $metadata = {
    name            => 'SubordinateItems Plugin',
    author          => 'Mark Hofstetter',
    date_authored   => '2020-10-25',
    date_updated    => "2026-12-08",
    minimum_version => '24.11.00.000',
    maximum_version => undef,
    version         => $VERSION,
    description     => 'this plugin selects subordinate items based on MARC773w and displays them in a separate tab in intranet'
};

sub new {
    my ( $class, $args ) = @_;

    ## We need to add our metadata here so our base class can access it
    $args->{'metadata'} = $metadata;
    $args->{'metadata'}->{'class'} = $class;

    my $self = $class->SUPER::new($args);

    $self->{cgi} = CGI->new();

    return $self;
}

sub configure {
    my ($self) = @_;
    my $cgi = $self->{cgi};
    my $schema = Koha::Database->schema;
    my $error;

    if ($cgi->request_method eq 'POST' && ($cgi->param('op') // '') eq 'cud-save-sort') {
        my $session = $cgi->cookie('CGISESSID');
        my $token = $cgi->param('csrf_token');
        return $self->output_html('', '403 Forbidden') unless $session && $token
            && Koha::Token->new->check_csrf({session_id => $session, token => $token});
        my @keys = qw(article_order volume_order);
        my %settings = map { $_ => scalar $cgi->param($_) } @keys;
        if (grep { !Koha::Plugin::HKS3::SubordinateItems::Settings::valid_order($_, $settings{$_}) } @keys) {
            $error = 1;
        } else {
            $schema->txn_do(sub { $self->store_data(\%settings) });
            return $self->go_home;
        }
    }

    my $template = $self->get_template({file => 'configure.tt'});
    $template->param(
        sort_settings => Koha::Plugin::HKS3::SubordinateItems::Settings::load($schema->storage->dbh),
        invalid_order => $error,
    );
    return $self->output_html($template->output, $error ? '400 Bad Request' : undef);
}


sub api_routes {
    my ( $self, $args ) = @_;

    my $spec_str = $self->mbf_read('openapi.json');
    my $spec     = decode_json($spec_str);

    return $spec;
}

sub api_namespace {
    my ( $self ) = @_;

    return 'subordinateitems';
}

sub static_routes {
    my ( $self, $args ) = @_;

    my $spec_str = $self->mbf_read('staticapi.json');
    my $spec     = decode_json($spec_str);

    return $spec;
}


sub opac_head {
    my ( $self ) = @_;

    return q|
<link href="/opac-tmpl/bootstrap/css/datatables-intra.css" rel="stylesheet" type="text/css">
<link href="/opac-tmpl/lib/datatables/datatables.css" rel="stylesheet" type="text/css">
    |;
}


sub opac_js {
    my ($self) = @_;
    return "<script>\n" . $self->mbf_read('subordinateitems.js') . "\n</script>";
}

sub intranet_js {
    my ( $self ) = @_;
    return $self->opac_js();
}
