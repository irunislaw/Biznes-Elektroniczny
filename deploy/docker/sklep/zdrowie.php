<?php
// Health check: 200 when the database answers, 503 otherwise. It does not load PrestaShop,
// because the shop redirects every request that does not use its own domain.

try {
    $p = (require __DIR__ . '/app/config/parameters.php')['parameters'];
    $p = array_map(fn ($value) => is_string($value) ? str_replace('%%', '%', $value) : $value, $p);
    $db = new PDO(
        "mysql:host={$p['database_host']};port={$p['database_port']};dbname={$p['database_name']}",
        $p['database_user'],
        $p['database_password'],
        [PDO::ATTR_TIMEOUT => 3]
    );
    $db->query('SELECT 1 FROM ps_shop_url LIMIT 1');
    echo 'OK';
} catch (Throwable $e) {
    http_response_code(503);
    echo 'BLAD';
}
