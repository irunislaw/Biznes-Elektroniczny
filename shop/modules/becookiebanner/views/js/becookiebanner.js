(function () {
  'use strict';

  var COOKIE_NAME = 'be_cookie_consent';
  var MAX_AGE = 31536000;

  function readChoice() {
    var match = document.cookie.match(new RegExp('(?:^|; )' + COOKIE_NAME + '=(granted|denied)(?:;|$)'));
    return match ? match[1] : '';
  }

  function saveChoice(choice) {
    var cookie = COOKIE_NAME + '=' + choice + '; max-age=' + MAX_AGE + '; path=/; SameSite=Lax';
    if (window.location.protocol === 'https:') {
      cookie += '; Secure';
    }
    document.cookie = cookie;
  }

  // Google sam nie kasuje swoich cookies. Nie wiemy, na jakiej są domenie, więc próbujemy każdej.
  function removeAnalyticsCookies() {
    var host = window.location.hostname.split('.');
    document.cookie.split('; ').forEach(function (item) {
      var name = item.split('=')[0];
      if (!/^_ga(_|$)/.test(name)) {
        return;
      }
      var expired = name + '=; max-age=0; path=/';
      document.cookie = expired;
      host.forEach(function (part, i) {
        document.cookie = expired + '; domain=' + host.slice(i).join('.');
      });
    });
  }

  function applyChoice(choice) {
    if (typeof window.gtag === 'function') {
      window.gtag('consent', 'update', { analytics_storage: choice });
    }
    if (choice === 'denied') {
      removeAnalyticsCookies();
    }
  }

  function init() {
    var banner = document.getElementById('be-cookie-banner');
    var settings = document.getElementById('be-cookie-settings');
    var current = readChoice();

    if (!banner) {
      return;
    }

    function reserveSpace() {
      document.body.style.paddingBottom = banner.hidden ? '' : banner.offsetHeight + 'px';
    }

    function toggle(visible) {
      banner.hidden = !visible;
      reserveSpace();
    }

    function syncChoice() {
      var choice = readChoice();
      if (choice === current) {
        return;
      }
      current = choice;
      applyChoice(choice || 'denied');
      toggle(choice === '');
    }

    toggle(current === '');
    if (current !== 'granted') {
      removeAnalyticsCookies();
    }

    if ('ResizeObserver' in window) {
      new ResizeObserver(reserveSpace).observe(banner);
    } else {
      window.addEventListener('resize', reserveSpace);
    }

    banner.querySelectorAll('[data-consent]').forEach(function (button) {
      button.addEventListener('click', function () {
        current = button.getAttribute('data-consent');
        saveChoice(current);
        applyChoice(current);
        toggle(false);
      });
    });

    if (settings) {
      settings.addEventListener('click', function () {
        toggle(true);
        banner.querySelector('[data-consent]').focus();
      });
    }

    window.addEventListener('pageshow', syncChoice);
    window.addEventListener('focus', syncChoice);
    document.addEventListener('visibilitychange', syncChoice);
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
})();
