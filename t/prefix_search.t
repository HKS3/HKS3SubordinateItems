use Modern::Perl;

use Cwd qw(abs_path);
use FindBin qw($Bin);
use lib abs_path("$Bin/..");
use Test::More;
use Test::MockModule;
use MARC::Record;
use MARC::Field;

use_ok('Koha::Plugin::HKS3::SubordinateItems::SubordinateItemsController');

# Exercise the real controller through query execution. All catalogue access is
# mocked; an empty result stops before rendering/XSLT and no database is changed.
{
    package Local::Biblio;
    sub record { return $_[0]->{record} }

    package Local::Controller;
    sub openapi { return $_[0] }
    sub valid_input { return $_[0] }
    sub validation { return $_[0] }
    sub param {
        return { biblionumber => 1, type => 'opac', lang => 'de-DE' }->{$_[1]};
    }
    sub render {
        my ($self, %args) = @_;
        $self->{response} = \%args;
        return $self;
    }

    package Local::Statement;
    sub execute {
        my ($self, @args) = @_;
        $self->{bind} = \@args;
        return 1;
    }
    sub fetchall_arrayref { return [] }

    package Local::Database;
    sub prepare {
        my ($self, $sql) = @_;
        $self->{sql} = $sql;
        return $self->{statement};
    }
}

my $biblios = Test::MockModule->new('Koha::Biblios');
my $context = Test::MockModule->new('C4::Context');

for my $case (
    ['without 003', '12345', undef, ['12345']],
    ['empty 003', '12345', '', ['12345']],
    ['with 003', '12345', 'AT-VwGH', ['12345', '(AT-VwGH)12345']],
    ['SQL metacharacters', "12'34", "agency') OR 1=1 --", ["12'34", "(agency') OR 1=1 --)12'34"]],
) {
    subtest $case->[0] => sub {
        my (undef, $control, $agency, $expected) = @$case;
        my $record = MARC::Record->new;
        $record->append_fields(MARC::Field->new('001', $control));
        $record->append_fields(MARC::Field->new('003', $agency)) if defined $agency;
        my $statement = bless {}, 'Local::Statement';
        my $database = bless { statement => $statement }, 'Local::Database';
        $biblios->mock(find => sub { return bless { record => $record }, 'Local::Biblio' });
        $context->mock(dbh => sub { return $database });
        my $controller = bless {}, 'Local::Controller';

        Koha::Plugin::HKS3::SubordinateItems::SubordinateItemsController::get($controller);

        is_deeply($statement->{bind}, $expected, 'both identifier forms bound, where available');
        my $placeholders = join ', ', ('?') x @$expected;
        like($database->{sql}, qr/WHERE s\.value IN \(\Q$placeholders\E\)/, 'one SQL placeholder per identifier');
        like($database->{sql}, qr/f\.tag = '773'.*s\.code = 'w'.*f\.tag = '830'.*s\.code = 'w'/s, 'both MARC link fields searched');
        unlike($database->{sql}, qr/\Q$control\E/, 'control number not interpolated into SQL');
        is($controller->{response}->{status}, 404, 'no subordinate results returns expected 404');
    };
}

subtest 'missing 001' => sub {
    my $record = MARC::Record->new;
    $record->append_fields(MARC::Field->new('003', 'AT-VwGH'));
    $biblios->mock(find => sub { return bless { record => $record }, 'Local::Biblio' });
    my $prepared = 0;
    $context->mock(dbh => sub { ++$prepared; return undef });
    my $controller = bless {}, 'Local::Controller';
    Koha::Plugin::HKS3::SubordinateItems::SubordinateItemsController::get($controller);
    is($controller->{response}->{status}, 404, 'missing control number returns 404');
};

done_testing();
