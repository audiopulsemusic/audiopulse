// AudioPulse invisible YouTube IFrame Player engine (PWA / Web only).
// Runs in the user's browser on youtube.com origin so playback uses the user's
// residential IP without Cloudflare datacenter bot-checks or CORS issues.
(function () {
  'use strict';

  var VIDEO_ID_RE = /^[a-zA-Z0-9_-]{11}$/;
  var STATE_IDLE = 0;
  var STATE_LOADING = 1;
  var STATE_BUFFERING = 2;
  var STATE_READY = 3;
  var STATE_COMPLETED = 4;

  var ERROR_MESSAGES = {
    2: 'Identifiant vidéo invalide.',
    5: 'Erreur de lecture HTML5 YouTube.',
    100: 'Vidéo introuvable ou supprimée.',
    101: 'Lecture intégrée refusée par le propriétaire.',
    150: 'Lecture intégrée refusée par le propriétaire.',
  };

  var apiPromise = null;
  var player = null;
  var playerReadyPromise = null;
  var pollTimer = null;
  var loadSeq = 0;
  var pendingLoad = null;
  var desiredVolume = 100;
  var isActiveVideo = false;
  var callbacks = {
    onState: null,
    onPosition: null,
    onError: null,
  };

  function emitState(playing, stateIndex, durationMs) {
    if (typeof callbacks.onState === 'function') {
      try {
        callbacks.onState(Boolean(playing), stateIndex | 0, Math.max(0, Math.round(durationMs || 0)));
      } catch (_) {}
    }
  }

  function emitPosition(positionMs) {
    if (typeof callbacks.onPosition === 'function') {
      try {
        callbacks.onPosition(Math.max(0, Math.round(positionMs || 0)));
      } catch (_) {}
    }
  }

  function emitError(code, message) {
    if (typeof callbacks.onError === 'function') {
      try {
        callbacks.onError(code | 0, String(message || 'Erreur YouTube'));
      } catch (_) {}
    }
  }

  function getDurationMs() {
    if (!player || typeof player.getDuration !== 'function') return 0;
    try {
      var d = Number(player.getDuration());
      return Number.isFinite(d) && d > 0 ? d * 1000 : 0;
    } catch (_) {
      return 0;
    }
  }

  function getPositionMs() {
    if (!player || typeof player.getCurrentTime !== 'function') return 0;
    try {
      var t = Number(player.getCurrentTime());
      return Number.isFinite(t) && t > 0 ? t * 1000 : 0;
    } catch (_) {
      return 0;
    }
  }

  function stopPolling() {
    if (pollTimer !== null) {
      clearInterval(pollTimer);
      pollTimer = null;
    }
  }

  function startPolling() {
    if (pollTimer !== null) return;
    pollTimer = setInterval(function () {
      if (!isActiveVideo || !player) {
        stopPolling();
        return;
      }
      emitPosition(getPositionMs());
    }, 250);
  }

  function settlePendingLoad(err) {
    if (!pendingLoad) return;
    var p = pendingLoad;
    pendingLoad = null;
    clearTimeout(p.timer);
    if (err) {
      p.reject(err);
    } else {
      p.resolve();
    }
  }

  function configureWebAudioSession() {
    try {
      if (navigator.audioSession && navigator.audioSession.type !== 'playback') {
        navigator.audioSession.type = 'playback';
      }
    } catch (_) {}
  }

  function ensureHostElement() {
    var existing = document.getElementById('ap-yt-host');
    if (existing) return existing;

    var host = document.createElement('div');
    host.id = 'ap-yt-host';
    host.setAttribute('aria-hidden', 'true');
    host.style.cssText =
      'position:fixed;left:-9999px;top:-9999px;width:200px;height:200px;' +
      'opacity:0.001;pointer-events:none;overflow:hidden;z-index:-1;';

    var mount = document.createElement('div');
    mount.id = 'ap-yt-player';
    host.appendChild(mount);
    document.body.appendChild(host);
    return host;
  }

  function loadIframeApi() {
    if (window.YT && typeof window.YT.Player === 'function') {
      return Promise.resolve();
    }
    if (apiPromise) return apiPromise;

    apiPromise = new Promise(function (resolve, reject) {
      var settled = false;
      var timeout = setTimeout(function () {
        if (!settled) {
          settled = true;
          apiPromise = null;
          reject(new Error('Délai dépassé lors du chargement de YouTube IFrame API.'));
        }
      }, 15000);

      var prevReady = window.onYouTubeIframeAPIReady;
      window.onYouTubeIframeAPIReady = function () {
        if (typeof prevReady === 'function') {
          try { prevReady(); } catch (_) {}
        }
        if (!settled) {
          settled = true;
          clearTimeout(timeout);
          resolve();
        }
      };

      var script = document.createElement('script');
      script.src = 'https://www.youtube.com/iframe_api';
      script.async = true;
      script.onerror = function () {
        if (!settled) {
          settled = true;
          clearTimeout(timeout);
          apiPromise = null;
          reject(new Error('Impossible de charger YouTube IFrame API.'));
        }
      };
      document.head.appendChild(script);
    });

    return apiPromise;
  }

  function ensurePlayer() {
    if (playerReadyPromise) return playerReadyPromise;

    playerReadyPromise = loadIframeApi().then(function () {
      ensureHostElement();
      return new Promise(function (resolve, reject) {
        var settled = false;
        var timer = setTimeout(function () {
          if (!settled) {
            settled = true;
            playerReadyPromise = null;
            reject(new Error('Délai dépassé lors de l\'initialisation du lecteur YouTube.'));
          }
        }, 15000);

        player = new window.YT.Player('ap-yt-player', {
          width: '200',
          height: '200',
          host: 'https://www.youtube-nocookie.com',
          playerVars: {
            playsinline: 1,
            controls: 0,
            disablekb: 1,
            fs: 0,
            rel: 0,
            modestbranding: 1,
            iv_load_policy: 3,
            origin: window.location.origin,
          },
          events: {
            onReady: function () {
              if (!settled) {
                settled = true;
                clearTimeout(timer);
                try {
                  player.setVolume(desiredVolume);
                } catch (_) {}
                resolve(player);
              }
            },
            onStateChange: function (event) {
              var st = event ? event.data : -1;
              if (st === window.YT.PlayerState.PLAYING) {
                isActiveVideo = true;
                startPolling();
                emitPosition(getPositionMs());
                emitState(true, STATE_READY, getDurationMs());
                settlePendingLoad(null);
              } else if (st === window.YT.PlayerState.PAUSED) {
                stopPolling();
                emitPosition(getPositionMs());
                emitState(false, STATE_READY, getDurationMs());
                settlePendingLoad(null);
              } else if (st === window.YT.PlayerState.CUED) {
                stopPolling();
                emitState(false, STATE_READY, getDurationMs());
                settlePendingLoad(null);
              } else if (st === window.YT.PlayerState.BUFFERING) {
                emitState(false, STATE_BUFFERING, getDurationMs());
              } else if (st === window.YT.PlayerState.ENDED) {
                stopPolling();
                isActiveVideo = false;
                emitPosition(getDurationMs());
                emitState(false, STATE_COMPLETED, getDurationMs());
              } else if (st === -1) {
                emitState(false, STATE_LOADING, 0);
              }
            },
            onError: function (event) {
              stopPolling();
              var code = event ? event.data : -1;
              var msg = ERROR_MESSAGES[code] || ('Erreur lecteur YouTube (' + code + ').');
              emitError(code, msg);
              emitState(false, STATE_IDLE, 0);
              settlePendingLoad(new Error(msg));
            },
          },
        });
      });
    });

    return playerReadyPromise;
  }

  window.__apYtEngine = {
    setCallbacks: function (onState, onPosition, onError) {
      callbacks.onState = onState || null;
      callbacks.onPosition = onPosition || null;
      callbacks.onError = onError || null;
    },

    load: function (videoId, startSeconds) {
      var cleanId = String(videoId || '').trim();
      if (!VIDEO_ID_RE.test(cleanId)) {
        return Promise.reject(new Error('Identifiant vidéo YouTube invalide.'));
      }

      var seq = ++loadSeq;
      configureWebAudioSession();
      stopPolling();
      settlePendingLoad(null);
      isActiveVideo = true;
      emitState(false, STATE_LOADING, 0);
      emitPosition((startSeconds || 0) * 1000);

      return ensurePlayer().then(function (p) {
        if (seq !== loadSeq) return;
        return new Promise(function (resolve, reject) {
          var timer = setTimeout(function () {
            if (pendingLoad && pendingLoad.seq === seq) {
              pendingLoad = null;
              resolve();
            }
          }, 12000);

          pendingLoad = { seq: seq, resolve: resolve, reject: reject, timer: timer };
          try {
            var start = Number(startSeconds);
            p.loadVideoById({
              videoId: cleanId,
              startSeconds: Number.isFinite(start) && start > 0 ? start : 0,
            });
            p.setVolume(desiredVolume);
          } catch (err) {
            settlePendingLoad(err);
          }
        });
      });
    },

    play: function () {
      configureWebAudioSession();
      if (!player) return;
      try {
        player.playVideo();
      } catch (_) {}
    },

    pause: function () {
      stopPolling();
      if (!player) return;
      try {
        player.pauseVideo();
      } catch (_) {}
    },

    seek: function (seconds) {
      if (!player) return;
      var s = Number(seconds);
      if (!Number.isFinite(s) || s < 0) s = 0;
      try {
        player.seekTo(s, true);
        emitPosition(s * 1000);
      } catch (_) {}
    },

    setVolume: function (volumePercent) {
      var v = Math.max(0, Math.min(100, Math.round(Number(volumePercent) || 0)));
      desiredVolume = v;
      if (!player) return;
      try {
        if (v > 0 && typeof player.isMuted === 'function' && player.isMuted()) {
          player.unMute();
        }
        player.setVolume(v);
      } catch (_) {}
    },

    stop: function () {
      loadSeq++;
      stopPolling();
      settlePendingLoad(null);
      isActiveVideo = false;
      if (player) {
        try {
          player.stopVideo();
        } catch (_) {}
      }
      emitState(false, STATE_IDLE, 0);
      emitPosition(0);
    },

    dispose: function () {
      loadSeq++;
      stopPolling();
      settlePendingLoad(null);
      isActiveVideo = false;
      if (player) {
        try {
          player.destroy();
        } catch (_) {}
        player = null;
      }
      playerReadyPromise = null;
      var host = document.getElementById('ap-yt-host');
      if (host && host.parentNode) {
        host.parentNode.removeChild(host);
      }
    },
  };
})();
