<?php
// Prepares the database and photos before Apache starts (docs/adr/0005-automatyczna-inicjalizacja.md):
//   no tables                 full initialization: dump, photos, administrator, domain, configuration
//   state "w toku"            finishes an interrupted initialization
//   any other shop database   domain, and the configuration only when its version in the image changed
// Tables without a state are treated as a shop with orders: nothing is loaded.
// Any doubt or error stops the container and leaves the data unchanged.

require __DIR__ . '/parameters.php';

// The same table as in deploy/dane/baza.sh
const STATE_TABLE = 'inicjalizacja_sklepu';
const IN_PROGRESS = 'w toku';
const DONE = 'gotowe';
const LOCK_WAIT_SECONDS = 1800;
const CHECK_SECONDS = 10;
const UNFINISHED = '!'; // added to the last complete configuration version while a new one is being applied
const MISSING_PHOTOS = 2; // exit code of deploy/dane/zdjecia.php
const AS_WWW_DATA = ['runuser', '-g', 'www-data', '-u', 'www-data', '--'];

$started = time();
$lock = 'inicjalizacja ' . env('DB_NAME');

// The lock disappears with the connection. Without it another container could work at the same time.
// The state disappears when somebody restores a backup, and nothing may change the restored data.
function checkOwnership(): void
{
    global $db, $lock, $state;
    try {
        $owned = (int) $db->query('SELECT IS_USED_LOCK(' . $db->quote($lock) . ') = CONNECTION_ID()')->fetchColumn() === 1
            && ($state !== IN_PROGRESS || $db->query('SELECT stan FROM ' . STATE_TABLE)->fetchColumn() === IN_PROGRESS);
    } catch (PDOException $e) {
        fail('utracona baza w trakcie inicjalizacji: ' . $e->getMessage());
    }
    if (!$owned) {
        fail('blokada albo stan bazy zmienily sie w trakcie inicjalizacji. Nic wiecej nie zmieniam');
    }
}

function step(string $name): void
{
    global $started;
    checkOwnership();
    printf("\n== %s (%d s)\n", $name, time() - $started);
}

function run(array $command, array $env = []): int
{
    $process = proc_open($command, [STDIN, STDOUT, STDERR], $pipes, null, $env + getenv());
    if ($process === false) {
        return 1;
    }
    $checked = time();
    while (($status = proc_get_status($process))['running']) {
        usleep(100000);
        if (time() - $checked >= CHECK_SECONDS) {
            checkOwnership();
            $checked = time();
        }
    }
    return $status['exitcode'];
}

function mustRun(array $command, array $env = []): void
{
    $code = run($command, $env);
    if ($code !== 0) {
        fail("kod $code: " . implode(' ', $command));
    }
}

// Empty string: there are no tables, so the dump can be loaded
function databaseState(PDO $db): string
{
    $tables = $db->query('SELECT TABLE_NAME FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE()')
        ->fetchAll(PDO::FETCH_COLUMN);
    $state = in_array(STATE_TABLE, $tables, true)
        ? (string) $db->query('SELECT stan FROM ' . STATE_TABLE)->fetchColumn()
        : '';
    if ($state === IN_PROGRESS) {
        return IN_PROGRESS;
    }
    if ($state === '' && array_diff($tables, [STATE_TABLE]) === []) {
        return '';
    }
    if (in_array('przerwane_odtwarzanie', $tables, true)) {
        fail('baza jest niepelna po przerwanym wczytywaniu albo odtwarzaniu. Nic nie zmieniam (docs/backup.md)');
    }
    if (!in_array('ps_shop_url', $tables, true)) {
        fail('w bazie sa tabele, ale nie ma tabel sklepu. Nic nie zmieniam');
    }
    return DONE;
}

function saveState(PDO $db, string $state, string $configVersion): void
{
    $db->exec('CREATE TABLE IF NOT EXISTS ' . STATE_TABLE
        . ' (id TINYINT PRIMARY KEY, stan VARCHAR(20) NOT NULL, konfiguracja VARCHAR(80) NOT NULL) ENGINE=InnoDB');
    $db->prepare('REPLACE INTO ' . STATE_TABLE . ' VALUES (1, ?, ?)')->execute([$state, $configVersion]);
}

// After a node failure the server does not know that the container is gone. The working container uses
// the connection every CHECK_SECONDS, so the server can quickly close a dead one and free its lock.
$db->exec('SET SESSION wait_timeout = 60');
while ((int) $db->query('SELECT GET_LOCK(' . $db->quote($lock) . ', 10)')->fetchColumn() !== 1) {
    if (time() - $started >= LOCK_WAIT_SECONDS) {
        fail('inny kontener zbyt dlugo trzyma blokade inicjalizacji');
    }
    echo "Czekam, az inny kontener skonczy inicjalizacje...\n";
}

// Only now: another container may have changed the state while this one was waiting
$state = databaseState($db);
$configVersion = trim((string) file_get_contents(__DIR__ . '/config-version'));
if ($configVersion === '') {
    fail('brak wersji konfiguracji w obrazie');
}

if ($state !== DONE) {
    // Checked before the first change
    $admin = ['ADMIN_MAIL' => env('ADMIN_MAIL'), 'ADMIN_PASSWD' => secret('admin_password')];
    foreach (['PS_DOMAIN', 'PS_ENABLE_SSL', 'ZDJECIA_URL'] as $name) {
        env($name);
    }

    echo $state === '' ? "Pusta baza: pelna inicjalizacja\n" : "Przerwana inicjalizacja: dokanczam\n";
    if ($state === '') {
        saveState($db, IN_PROGRESS, '');
        $state = IN_PROGRESS;
    }

    step('1/5 Zrzut bazy');
    mustRun(['bash', '/opt/dane/baza.sh', 'wczytaj']);

    step('2/5 Zdjecia');
    if (run(['bash', '/opt/dane/zdjecia.sh', 'jest']) === 0) {
        echo "Zdjecia z tej wersji danych juz sa\n";
    } else {
        mustRun(['bash', '/opt/dane/zdjecia.sh', 'strumien']);
        // Each process needs memory and a connection to the shared database
        $code = run(
            [...AS_WWW_DATA, 'bash', '/opt/dane/zdjecia.sh', 'uzupelnij'],
            ['ZDJECIA_PROCESY' => getenv('ZDJECIA_PROCESY') ?: '2']
        );
        if ($code === 0) {
            mustRun(['bash', '/opt/dane/zdjecia.sh', 'oznacz']);
        } elseif ($code === MISSING_PHOTOS) {
            // The next start would not find them either
            echo "UWAGA: brakuje czesci zdjec (lista wyzej). Sklep wystartuje bez nich\n";
        } else {
            fail("kod $code: tworzenie miniatur");
        }
    }

    step('3/5 Administrator');
    mustRun([...AS_WWW_DATA, 'php', '/opt/dane/dopasuj.php'], $admin);
} else {
    echo "Baza ma juz dane: tylko domena i konfiguracja\n";
}

step('4/5 Domena');
mustRun([...AS_WWW_DATA, 'php', '/opt/dane/dopasuj.php', 'domena']);

step('5/5 Konfiguracja');
$current = '';
if ($state === DONE) {
    try {
        $current = (string) $db->query('SELECT konfiguracja FROM ' . STATE_TABLE)->fetchColumn();
    } catch (PDOException $e) {
        // 42S02: no state table, the dump was loaded by hand
        if ($e->getCode() !== '42S02') {
            throw $e;
        }
    }
}
if ($current === $configVersion) {
    echo "Bez zmian w tej wersji obrazu\n";
    // GA_ACCOUNT_ID can change without a new image. The shop must start even when this fails
    if (run([...AS_WWW_DATA, 'php', '/opt/prestashop-config/analityka.php']) !== 0) {
        echo "UWAGA: ustawienie Google Analytics sie nie udalo (blad wyzej)\n";
    }
} else {
    $previous = rtrim($current, UNFINISHED);
    if ($state === DONE) {
        // When the configuration fails halfway, the next start repeats it, also in the previous image after a rollback
        saveState($db, DONE, $previous . UNFINISHED);
    }
    $code = run([...AS_WWW_DATA, 'bash', '/opt/start/configure.sh']);
    if ($code !== 0 && $previous !== $configVersion) {
        fail("kod $code: /opt/start/configure.sh");
    }
    // Old menu and slides would stay in the cache of this container
    mustRun(['bash', '-c', 'rm -rf /var/www/html/var/cache/*']);
    if ($code === 0) {
        step('Zapis stanu');
        saveState($db, DONE, $configVersion);
    } else {
        // This image has already worked on this database, and there may be nothing older to go back to
        echo "UWAGA: konfiguracja sie nie udala (blad wyzej). Sklep startuje, nastepny start sprobuje jeszcze raz\n";
    }
}
printf("\nSklep gotowy po %d s\n", time() - $started);
