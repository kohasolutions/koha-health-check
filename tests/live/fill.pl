#!/usr/bin/perl
# Fills a new instance's database the way Koha's web installer does (schema, MARC21, every data file the installer
# marks mandatory or ticks by default, version, languages), then what its first screens make (a library, a patron
# category, an administrator, an item type), then 25 catalogue records saved through Koha's own AddBiblio.
#   sudo koha-shell library -c 'perl /tmp/fill.pl'
# Used only by the live test (tests/live.sh); a library runs the web installer.
use Modern::Perl;
use C4::Context;
use C4::Installer;
use C4::Languages;
use Koha::Libraries;
use Koha::Patron::Categories;
use Koha::Patrons;
use Koha::ItemTypes;
use C4::Biblio qw( AddBiblio );
use MARC::Record;
use MARC::Field;

my $installer = C4::Installer->new;
my $error     = $installer->load_db_schema;
die "schema: $error\n" if $error;
$installer->set_marcflavour_syspref('MARC21');

my ( undef, $frameworks ) = $installer->marc_framework_sql_list( 'en', 'MARC21' );
my ( undef, $levels )     = $installer->sample_data_sql_list('en');
my @files =
    map  { $_->{fwkfile} }
    grep { $_->{mandatory} || $_->{checked} }
    map  { @{ $_->{frameworks} } } @$frameworks, @$levels;

$installer->load_sql_in_order( 'en', C4::Languages::getAllLanguages(), @files );
# install.pl:288 (op cud-addframeworks) loads the Elasticsearch field mappings right after the SQL; without it an
# instance switched to Elasticsearch later builds an index with no local-number__sort and every search fails.
require Koha::SearchEngine::Elasticsearch;
Koha::SearchEngine::Elasticsearch->reset_elasticsearch_mappings;
$installer->set_version_syspref;
$installer->set_languages_syspref('en');

# Onboarding, as installer/onboarding.pl stores it (lines 66-283): one of each, with the values a reader types there.
Koha::Library->new( { branchcode => 'MAIN', branchname => 'Main library' } )->store;
my $category = Koha::Patron::Category->new(
    {
        categorycode => 'S', description => 'Staff', category_type => 'S', overduenoticerequired => 0,
        default_privacy => 'default', enrolmentperiod => 99,
    }
)->store;
Koha::Patron->new(
    {
        surname => 'Administrator', firstname => 'Koha', cardnumber => '1', branchcode => 'MAIN', categorycode => 'S',
        userid  => 'koha', privacy => 'default', address => '', city => '', flags => 1,
        dateexpiry => $category->get_expiry_date,
    }
)->store;
Koha::ItemType->new( { itemtype => 'BK', description => 'Books' } )->store;
for my $n ( 1 .. 25 ) {
    my $record = MARC::Record->new;
    $record->append_fields(
        MARC::Field->new( '245', '1', '0', a => "Test title $n" ),
        MARC::Field->new( '942', ' ', ' ', c => 'BK' ),
    );
    AddBiblio( $record, '' );
}
print 'database filled: ', scalar(@files), " data files, version ", C4::Context->preference('Version'), "\n";
