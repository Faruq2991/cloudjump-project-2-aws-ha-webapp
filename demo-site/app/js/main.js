document.addEventListener('DOMContentLoaded', () => {
  const toggle = document.querySelector('.menu-toggle');
  const nav = document.querySelector('.nav');
  if (toggle && nav) toggle.addEventListener('click', () => {
    const open = nav.classList.toggle('open');
    toggle.setAttribute('aria-expanded', String(open));
  });

  const form = document.getElementById('contact-form');
  if (form) form.addEventListener('submit', event => {
    event.preventDefault();
    if (!form.reportValidity()) return;
    const name = document.getElementById('name').value.trim();
    document.getElementById('form-message').textContent =
      `Thanks${name ? ', ' + name : ''}. Your demo enquiry has been validated locally. No data was sent.`;
    form.reset();
  });

  const refresh = document.getElementById('refresh-demo');
  if (refresh) refresh.addEventListener('click', () => {
    const rand = (min, max) => Math.floor(Math.random() * (max - min + 1)) + min;
    document.getElementById('requests').innerHTML = `${rand(900, 1800).toLocaleString()} <small>req/min</small>`;
    document.getElementById('latency').innerHTML = `${rand(120, 320)} <small>ms</small>`;
    document.getElementById('instances').innerHTML = `${rand(3, 6)} <small>/ 6</small>`;
    document.getElementById('errors').innerHTML = `${(Math.random() * .7).toFixed(2)}<small>%</small>`;
    document.getElementById('updated').textContent = 'Demo values refreshed just now.';
    document.querySelectorAll('#traffic-chart .bar').forEach(bar => {
      bar.style.height = `${rand(35, 95)}%`;
    });
  });
});