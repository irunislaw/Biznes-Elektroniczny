<?php

if (!defined('_PS_VERSION_')) {
    exit;
}

class BeAnalityka extends Module
{
    private const REGISTRATION_KEY = 'be_rejestracja';
    public const HOOKS = [
        'actionCustomerAccountAdd',
        'actionObjectCustomerUpdateBefore',
        'actionFrontControllerSetMedia',
        'displayBeforeBodyClosingTag',
    ];

    public function __construct()
    {
        $this->name = 'beanalityka';
        $this->tab = 'analytics_stats';
        $this->version = '1.0.0';
        $this->author = 'Zespol BE';
        $this->need_instance = 0;
        $this->ps_versions_compliancy = ['min' => '8.0.0', 'max' => _PS_VERSION_];

        parent::__construct();

        $this->displayName = 'Zdarzenia Google Analytics';
        $this->description = 'Wysyła do GA4 założenie konta i kliknięcie slajdu na stronie głównej.';
    }

    public function install()
    {
        return parent::install() && $this->registerHook(self::HOOKS);
    }

    public function hookActionCustomerAccountAdd($params)
    {
        $customer = $params['newCustomer'] ?? null;

        if ($customer instanceof Customer && !$customer->is_guest) {
            $this->rememberRegistration();
        }
    }

    // Gość, który zakłada konto, nie wywołuje actionCustomerAccountAdd: sklep zmienia jego dotychczasowy wpis.
    public function hookActionObjectCustomerUpdateBefore($params)
    {
        $customer = $params['object'] ?? null;

        if (!$customer instanceof Customer
            || $customer->is_guest
            || !$this->context->controller instanceof FrontController
        ) {
            return;
        }

        $wasGuest = Db::getInstance()->getValue(
            'SELECT is_guest FROM `' . _DB_PREFIX_ . 'customer` WHERE id_customer = ' . (int) $customer->id,
            false
        );

        if ($wasGuest) {
            $this->rememberRegistration();
        }
    }

    // Po rejestracji sklep od razu przekierowuje, więc zdarzenie wyśle dopiero następna strona.
    // Bez write(): sklep sam zapisze ciasteczko, a kolejny nagłówek nie mieści się w limicie nginx (błąd 502).
    private function rememberRegistration(): void
    {
        $this->context->cookie->{self::REGISTRATION_KEY} = 1;
    }

    public function hookActionFrontControllerSetMedia()
    {
        if ($this->context->controller->php_self !== 'index') {
            return;
        }

        $this->context->controller->registerJavascript(
            'module-beanalityka-script',
            'modules/' . $this->name . '/views/js/beanalityka.js',
            ['position' => 'bottom', 'priority' => 200, 'version' => $this->version]
        );
    }

    public function hookDisplayBeforeBodyClosingTag()
    {
        if (empty($this->context->cookie->{self::REGISTRATION_KEY})) {
            return '';
        }

        unset($this->context->cookie->{self::REGISTRATION_KEY});
        $this->context->cookie->write();

        return $this->fetch('module:' . $this->name . '/views/templates/hook/registration.tpl');
    }
}
