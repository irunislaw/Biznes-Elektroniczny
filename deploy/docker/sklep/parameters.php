<?php
// Waits for the database and writes app/config/parameters.php from environment variables
// and Docker secrets. The keys must stay the same between starts, a change logs customers out.

const TARGET = '/var/www/html/app/config/parameters.php';
const DB_WAIT_SECONDS = 120;

function fail(string $message): void
{
    fwrite(STDERR, "BLAD: $message\n");
    exit(1);
}

function env(string $name): string
{
    $value = (string) getenv($name);
    if ($value === '') {
        fail("brak zmiennej $name");
    }
    return $value;
}

function secret(string $name): string
{
    $value = trim((string) @file_get_contents("/run/secrets/$name"));
    if ($value === '') {
        fail("brak sekretu /run/secrets/$name");
    }
    return $value;
}

$parameters = [
    'database_host' => env('DB_SERVER'),
    'database_port' => getenv('DB_PORT') ?: '3306',
    'database_name' => env('DB_NAME'),
    'database_user' => env('DB_USER'),
    'database_password' => secret('db_password'),
    'database_prefix' => 'ps_',
    'database_engine' => 'InnoDB',
    'cookie_key' => secret('cookie_key'),
    'cookie_iv' => secret('cookie_iv'),
    'new_cookie_key' => secret('new_cookie_key'),
    'secret' => secret('secret'),
    // The admin API is not used, but its services refer to these parameters
    'api_public_key' => '',
    'api_private_key' => '',
    'mailer_transport' => 'smtp',
    'mailer_host' => '127.0.0.1',
    'mailer_user' => '',
    'mailer_password' => '',
    'ps_caching' => 'CacheMemcache',
    'ps_cache_enable' => false,
    'ps_creation_date' => '2026-12-27',
    'locale' => 'pl-PL',
    'use_debug_toolbar' => false,
];

$dsn = sprintf(
    'mysql:host=%s;port=%s;dbname=%s',
    $parameters['database_host'],
    $parameters['database_port'],
    $parameters['database_name']
);
$deadline = time() + DB_WAIT_SECONDS;
while (true) {
    try {
        $db = new PDO($dsn, $parameters['database_user'], $parameters['database_password'], [PDO::ATTR_TIMEOUT => 5]);
        break;
    } catch (PDOException $e) {
        if (time() >= $deadline) {
            fail('brak polaczenia z baza: ' . $e->getMessage());
        }
        echo 'Czekam na baze... (' . $e->getMessage() . ")\n";
        sleep(3);
    }
}

try {
    $db->query('SELECT 1 FROM ps_shop_url LIMIT 1');
} catch (PDOException $e) {
    fail('nie mozna odczytac tabel sklepu (czy zrzut jest wczytany?): ' . $e->getMessage());
}

// PrestaShop reads % as the start of a Symfony parameter
$parameters = array_map(fn ($value) => is_string($value) ? str_replace('%', '%%', $value) : $value, $parameters);

touch(TARGET);
chmod(TARGET, 0640);
chown(TARGET, 'www-data');
chgrp(TARGET, 'www-data');
if (!file_put_contents(TARGET, '<?php return ' . var_export(['parameters' => $parameters], true) . ";\n")) {
    fail('nie udalo sie zapisac parameters.php');
}
echo "parameters.php: OK\n";
