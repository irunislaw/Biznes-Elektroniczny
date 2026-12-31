(function () {
  'use strict';

  document.addEventListener('click', function (event) {
    var link = event.target.closest('#carousel .carousel-item a');

    if (!link || typeof window.gtag !== 'function') {
      return;
    }

    var slide = link.closest('.carousel-item');
    var image = link.querySelector('img');

    window.gtag('event', 'klik_promocja', {
      nazwa_slajdu: image ? image.alt : '',
      pozycja: Array.from(slide.parentNode.children).indexOf(slide) + 1,
      adres_docelowy: link.href,
    });
  });
})();
