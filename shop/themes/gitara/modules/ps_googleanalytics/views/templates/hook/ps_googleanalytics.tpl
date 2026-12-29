{* Kopia szablonu modułu ps_googleanalytics 6.1.0. Jedyna zmiana: bez 'debug_mode': false.
   Według dokumentacji Google false nie wyłącza trybu debugowania, trzeba usunąć cały parametr.
   Po zmianie wersji modułu porównaj z jego szablonem. *}
<script async src="https://www.googletagmanager.com/gtag/js?id={$gaAccountId|escape:'htmlall':'UTF-8'}"></script>
<script>
  window.dataLayer = window.dataLayer || [];
  {literal}function gtag(){dataLayer.push(arguments);}{/literal}
  gtag('js', new Date());
  gtag(
    'config',
    '{$gaAccountId|escape:'htmlall':'UTF-8'}',
    {ldelim}
      {if $gaAnonymizeEnabled}'anonymize_ip': true,{/if}
      {if $userId && !$backOffice}'user_id': '{$userId|escape:'htmlall':'UTF-8'}',{/if}
      {if $backOffice && !$trackBackOffice}'non_interaction': true, 'send_page_view': false{/if}
    {rdelim}
  );
</script>
