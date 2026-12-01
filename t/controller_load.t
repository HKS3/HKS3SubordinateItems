use Modern::Perl;

use Cwd qw(abs_path);
use FindBin qw($Bin);
use lib abs_path("$Bin/..");
use Test::More;
use Test::MockModule;

use_ok('Koha::Plugin::HKS3::SubordinateItems::SubordinateItemsController');
use_ok('Koha::Plugin::HKS3::SubordinateItems');
my $plugin=bless {},'Koha::Plugin::HKS3::SubordinateItems';
like($plugin->opac_js,qr/counts_only: 1/,'plugin hook loads the bundled paged JavaScript');

my $path = "$Bin/../Koha/Plugin/HKS3/SubordinateItems/SubordinateItemsController.pm";
open my $source, '<', $path or die "read $path: $!";
my $code = do { local $/; <$source> };
close $source;
unlike( $code, qr/^\s*use\s+C4::External::Amazon\b/m, 'does not import the removed Amazon module' );

my %preferences;
my $context = Test::MockModule->new('C4::Context');
$context->mock( preference => sub { return $preferences{ $_[1] } // 0 } );
my $cover = \&Koha::Plugin::HKS3::SubordinateItems::SubordinateItemsController::image_link;

is( $cover->('9781234567890', q{}, 1), '<div></div>', 'disabled covers produce no external image' );
$preferences{OPACAmazonCoverImages} = 1;
like( $cover->('9781234567890', q{}, 1), qr{https://images-na\.ssl-images-amazon\.com/images/P/9781234567890}, 'Amazon cover URL still renders without the module' );
$preferences{OPACAmazonCoverImages} = 0;
$preferences{GoogleJackets} = 1;
like( $cover->('9781234567890', q{}, 1), qr{https://books\.google\.com/books/content\?vid=ISBN9781234567890}, 'Google cover URL still renders' );

done_testing();
