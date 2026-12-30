<?php

// Google Analytics 4: moduł ps_googleanalytics (pliki pobiera modul-ga4.sh) i jego ustawienia.
// Identyfikator strumienia (G-...) jest w zmiennej GA_ACCOUNT_ID. Bez niego sklep działa, ale niczego nie mierzy.

require_once '/var/www/html/config/config.inc.php';
require_once __DIR__ . '/helpers.php';

$moduleName = 'ps_googleanalytics';

$idGa = trim((string) getenv('GA_ACCOUNT_ID'));
if ($idGa !== '' && !preg_match('/^G-[A-Z0-9]+$/', $idGa)) {
    throw new RuntimeException("GA_ACCOUNT_ID ma zly format: $idGa (powinno byc G-XXXXXXXXXX)");
}

// W CLI aktualizacja tłumaczeń po instalacji kończy się błędem (brak kontenera Symfony).
Module::updateTranslationsAfterInstall(false);

$module = Module::getInstanceByName($moduleName);

if (!$module) {
    throw new RuntimeException("Nie znaleziono modulu $moduleName w katalogu modules");
}

if (!Module::isInstalled($moduleName)) {
    if (!$module->install()) {
        throw new RuntimeException("Nie udalo sie zainstalowac modulu $moduleName: " . implode('; ', $module->getErrors()));
    }
} else {
    if (!Module::isEnabled($moduleName) && !$module->enable()) {
        throw new RuntimeException("Nie udalo sie wlaczyc modulu $moduleName");
    }
    // Instalator PrestaShop i zrzut bazy mają wersję 5.0.2. Między nią a 6.1.0 moduł nie ma skryptów
    // aktualizacji (katalog upgrade/), więc w bazie zmienia się tylko numer wersji.
    Module::upgradeModuleVersion($moduleName, $module->version);
}

ustaw('GA_ACCOUNT_ID', $idGa);
// Włączone dosyłałoby z panelu zamówienia, których nie zmierzyła przeglądarka, także testowe.
ustaw('GA_BACKLOAD_ENABLED', '0');

echo "Google Analytics ($moduleName {$module->version}): "
    . ($idGa === '' ? "wylaczone, brak GA_ACCOUNT_ID\n" : "OK, $idGa\n");
