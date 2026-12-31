{* Kopia szablonu modułu ps_googleanalytics 6.1.0. Dwie zmiany: bez 'debug_mode': false i zgoda na cookies na początku.
   Według dokumentacji Google false nie wyłącza trybu debugowania, trzeba usunąć cały parametr.
   Po zmianie wersji modułu porównaj z jego szablonem. *}
{literal}
<script>
  window.dataLayer = window.dataLayer || [];
  function gtag(){dataLayer.push(arguments);}
  gtag('consent', 'default', {
    'ad_storage': 'denied',
    'ad_user_data': 'denied',
    'ad_personalization': 'denied',
    'analytics_storage': 'denied'
  });
  if (document.cookie.split('; ').indexOf('be_cookie_consent=granted') !== -1) {
    gtag('consent', 'update', {'analytics_storage': 'granted'});
  }
</script>
{/literal}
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
