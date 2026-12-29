<?php

// Jakość JPEG, z którą PrestaShop zapisuje zdjęcia i miniatury (domyślnie 90). Musi być ustawiona
// przed importem, bo od niej zależy rozmiar plików w img/.

require_once '/var/www/html/config/config.inc.php';
require_once __DIR__ . '/helpers.php';

ustaw('PS_JPEG_QUALITY', 80);

echo "Jakość zdjęć JPEG (80): OK\n";
