// Audio profiles for jellyfin-desktop. Adds a button next to the audio track button in
// the video player that cycles mpv audio filters, so the TV's sound can be adjusted
// without a rebuild. Other clients have no mpv bridge (window.api), so they never
// see the button.
(() => {
  if (!window.apiPromise) return;

  // Downmix with the centre (dialogue) channel at full level and the surrounds at
  // half, before mpv's own downmix. Stereo sources pass through it unchanged.
  // dialoguenhance then lifts the voice, and the EQ tames the boom of the audio
  // tower (-6 dB below 150 Hz, +3 dB at 2.5 kHz, with -3 dB of headroom).
  const dialogue = [
    'aresample=ochl=stereo:clev=1.0:slev=0.5',
    'dialoguenhance',
    'volume=-3dB',
    'bass=g=-6:f=150',
    'equalizer=f=2500:t=q:w=1:g=3',
  ].join(',');

  const profiles = [
    { name: 'Flat', graph: null },
    { name: 'Dialogue', graph: dialogue },
    // Dialogue plus a dynamic normalizer: quiet speech up, explosions down.
    { name: 'Night', graph: `${dialogue},dynaudnorm=f=200:g=15:p=0.9:m=10` },
  ];

  const storageKey = 'nunix-audio-profile';
  const filterLabel = '@nunixaudio';

  let current = Math.max(
    0,
    profiles.findIndex((p) => p.name === localStorage.getItem(storageKey)),
  );

  // mpv keeps the filter across files, so it is applied once at startup and on
  // every change. Removing a filter that isn't there is a harmless mpv error.
  const apply = () => {
    const player = window.api.player;
    const profile = profiles[current];
    player.userCommand(`af remove ${filterLabel}`);
    if (profile.graph) {
      player.userCommand(`af add ${filterLabel}:lavfi=[${profile.graph}]`);
    }
  };

  const toast = (text) => {
    let el = document.getElementById('nunixAudioProfileToast');
    if (!el) {
      el = document.createElement('div');
      el.id = 'nunixAudioProfileToast';
      el.style.cssText =
        'position:fixed;top:2em;left:50%;transform:translateX(-50%);z-index:99999;' +
        'padding:.6em 1.2em;border-radius:.4em;background:rgba(0,0,0,.8);color:#fff;' +
        'font-size:1.4em;pointer-events:none;transition:opacity .3s';
      document.body.appendChild(el);
    }
    el.textContent = text;
    el.style.opacity = '1';
    clearTimeout(el.hideTimer);
    el.hideTimer = setTimeout(() => (el.style.opacity = '0'), 1500);
  };

  const addButton = () => {
    const audioButton = document.querySelector('.videoOsdBottom .btnAudio');
    if (!audioButton || audioButton.parentElement.querySelector('.btnAudioProfile')) return;

    const template = document.createElement('template');
    template.innerHTML =
      '<button is="paper-icon-button-light" class="btnAudioProfile autoSize">' +
      '<span class="xlargePaperIconButton material-icons graphic_eq" aria-hidden="true"></span>' +
      '</button>';
    const button = template.content.firstElementChild;
    button.title = `Audio profile: ${profiles[current].name}`;
    button.addEventListener('click', () => {
      current = (current + 1) % profiles.length;
      localStorage.setItem(storageKey, profiles[current].name);
      apply();
      button.title = `Audio profile: ${profiles[current].name}`;
      toast(`Audio: ${profiles[current].name}`);
    });
    audioButton.after(button);
  };

  window.apiPromise.then(() => {
    apply();
    new MutationObserver(addButton).observe(document.body, { childList: true, subtree: true });
    addButton();
  });
})();
