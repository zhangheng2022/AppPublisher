const toggle = document.getElementById('theme');
const system = matchMedia('(prefers-color-scheme: dark)');
const picture = document.querySelector('.shot');
function applyTheme(dark) {
  document.documentElement.style.colorScheme = dark ? 'dark' : 'light';
  toggle.textContent = dark ? '☀' : '☾';
  toggle.ariaLabel = dark ? '切换到浅色主题' : '切换到深色主题';
  if (picture) {
    picture.querySelector('source').media = dark ? 'all' : 'not all';
    picture.href = picture.querySelector(dark ? 'source' : 'img').getAttribute(dark ? 'srcset' : 'src');
  }
}
let saved;
try { saved = localStorage.getItem('appPublisher.theme'); } catch {}
applyTheme(saved ? saved === 'dark' : system.matches);
toggle.hidden = false;
toggle.addEventListener('click', () => {
  saved = document.documentElement.style.colorScheme === 'dark' ? 'light' : 'dark';
  applyTheme(saved === 'dark');
  try { localStorage.setItem('appPublisher.theme', saved); } catch {}
});
system.addEventListener('change', () => { if (!saved) applyTheme(system.matches); });
