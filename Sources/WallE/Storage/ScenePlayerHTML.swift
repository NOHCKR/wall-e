import Foundation

enum ScenePlayerHTML {
    static func generate() -> String {
        return """
        <!DOCTYPE html>
        <html lang="en">
        <head>
          <meta charset="UTF-8" />
          <meta name="viewport" content="width=device-width, initial-scale=1.0" />
          <title>Wall-E Scene Player</title>
          <style>
            *, *::before, *::after { box-sizing: border-box; margin: 0; padding: 0; }
            html, body {
              width: 100%;
              height: 100%;
              overflow: hidden;
              background: #040508;
              user-select: none;
              -webkit-user-select: none;
            }
            #glCanvas, #fxCanvas {
              position: fixed;
              inset: 0;
              width: 100vw;
              height: 100vh;
              display: block;
            }
            #fxCanvas {
              pointer-events: none;
            }
          </style>
        </head>
        <body>
          <canvas id="glCanvas"></canvas>
          <canvas id="fxCanvas"></canvas>
          <script>
          (async function() {
            'use strict';

            const glCanvas = document.getElementById('glCanvas');
            const fxCanvas = document.getElementById('fxCanvas');
            const fxCtx = fxCanvas.getContext('2d');
            const gl = glCanvas.getContext('webgl2', {
              alpha: false,
              antialias: true,
              powerPreference: 'low-power',
              premultipliedAlpha: false
            }) || glCanvas.getContext('webgl', {
              alpha: false,
              antialias: true,
              powerPreference: 'low-power'
            });

            // -----------------------------------------------------------------
            // Wall-E Bridge State (Cursor, Pause, Audio, User Properties)
            // -----------------------------------------------------------------
            const state = {
              paused: Boolean(window.__wallpaperPaused),
              elapsed: 0,
              lastTime: performance.now(),
              rafId: null,
              targetNx: 0,
              targetNy: 0,
              smoothNx: 0,
              smoothNy: 0,
              userProps: {},
              audioElements: []
            };

            window.addEventListener('wallpaper:cursor', (ev) => {
              if (ev && ev.detail && Number.isFinite(ev.detail.nx)) {
                state.targetNx = Math.max(-1, Math.min(1, ev.detail.nx));
                state.targetNy = Math.max(-1, Math.min(1, ev.detail.ny));
              }
            });

            window.addEventListener('mousemove', (ev) => {
              const w = window.innerWidth || 1;
              const h = window.innerHeight || 1;
              state.targetNx = Math.max(-1, Math.min(1, (ev.clientX / w) * 2 - 1));
              state.targetNy = Math.max(-1, Math.min(1, -((ev.clientY / h) * 2 - 1)));
            });

            function setPaused(next) {
              const p = Boolean(next);
              if (state.paused === p) return;
              state.paused = p;
              for (const a of state.audioElements) {
                try { p ? a.pause() : a.play().catch(() => {}); } catch (_) {}
              }
              if (p) {
                if (state.rafId !== null) {
                  cancelAnimationFrame(state.rafId);
                  state.rafId = null;
                }
              } else {
                state.lastTime = performance.now();
                scheduleFrame();
              }
            }

            window.wallpaperPropertyListener = {
              applyUserProperties(props) {
                if (!props) return;
                for (const [k, v] of Object.entries(props)) {
                  state.userProps[k] = (v && typeof v === 'object' && 'value' in v) ? v.value : v;
                }
                if (state.paused) renderOnce(0);
              },
              setPaused(p) { setPaused(p); }
            };

            window.addEventListener('wallpaper:pause', (ev) => {
              if (ev && ev.detail) setPaused(ev.detail.paused);
            });

            const origPause = window.__setWallpaperPaused;
            window.__setWallpaperPaused = function(p) {
              if (typeof origPause === 'function') { try { origPause(p); } catch (_) {} }
              setPaused(p);
            };

            // -----------------------------------------------------------------
            // Helpers for Scene JSON & Texture Resolution
            // -----------------------------------------------------------------
            async function fetchJSON(url) {
              try {
                const res = await fetch(url);
                if (!res.ok) return null;
                return await res.json();
              } catch (_) { return null; }
            }

            function resolveBindable(val, fallback) {
              if (val === undefined || val === null) return fallback;
              if (typeof val === 'object' && !Array.isArray(val)) {
                if (val.user && val.user in state.userProps) {
                  return state.userProps[val.user];
                }
                if ('value' in val) return val.value;
                return fallback;
              }
              return val;
            }

            function parseVec(val, fallback) {
              const raw = resolveBindable(val, null);
              if (Array.isArray(raw)) return raw.map(Number);
              if (typeof raw === 'string') {
                const nums = raw.trim().split(/[\\s,]+/).map(Number).filter(Number.isFinite);
                if (nums.length > 0) return nums;
              }
              return fallback;
            }

            function parseBool(val, fallback = true) {
              const raw = resolveBindable(val, fallback);
              if (typeof raw === 'boolean') return raw;
              if (typeof raw === 'number') return raw !== 0;
              if (typeof raw === 'string') return raw.toLowerCase() === 'true' || raw === '1';
              return fallback;
            }

            function parseNum(val, fallback = 1.0) {
              const raw = resolveBindable(val, fallback);
              const n = Number(raw);
              return Number.isFinite(n) ? n : fallback;
            }

            function resolveTexURL(name, texMap) {
              if (!name || typeof name !== 'string') return null;
              let key = name.replace(/\\\\/g, '/').toLowerCase();
              if (texMap[key]) return texMap[key];
              const noExt = key.replace(/\\.tex$/, '');
              if (texMap[noExt]) return texMap[noExt];
              if (texMap['materials/' + noExt]) return texMap['materials/' + noExt];
              if (noExt.startsWith('materials/') && texMap[noExt.slice(10)]) return texMap[noExt.slice(10)];
              return null;
            }

            function loadImage(url) {
              return new Promise((resolve) => {
                if (!url) return resolve(null);
                const img = new Image();
                img.crossOrigin = 'anonymous';
                img.onload = () => resolve(img);
                img.onerror = () => resolve(null);
                img.src = url;
              });
            }

            // -----------------------------------------------------------------
            // WebGL2 Layer Shader (Supports Masked Waves, Shake, Pulse, Shine, CRT, Grain)
            // -----------------------------------------------------------------
            function createProgram(vs, fs) {
              const compile = (type, src) => {
                const s = gl.createShader(type);
                gl.shaderSource(s, src);
                gl.compileShader(s);
                return s;
              };
              const p = gl.createProgram();
              gl.attachShader(p, compile(gl.VERTEX_SHADER, vs));
              gl.attachShader(p, compile(gl.FRAGMENT_SHADER, fs));
              gl.linkProgram(p);
              return p;
            }

            const vsSource = `
              attribute vec2 aPos;
              attribute vec2 aUv;
              uniform vec2 uCenter;
              uniform vec2 uHalfSize;
              uniform float uRotation;
              uniform vec2 uViewport;
              varying vec2 vUv;
              void main() {
                vUv = aUv;
                vec2 local = aPos * uHalfSize;
                float c = cos(uRotation);
                float s = sin(uRotation);
                vec2 rotated = vec2(local.x * c - local.y * s, local.x * s + local.y * c);
                vec2 world = uCenter + rotated;
                vec2 ndc = (world / uViewport) * 2.0 - 1.0;
                gl_Position = vec4(ndc.x, ndc.y, 0.0, 1.0);
              }
            `;

            const fsSource = `
              precision highp float;
              varying vec2 vUv;
              uniform sampler2D uTex;
              uniform sampler2D uWaterMask;
              uniform sampler2D uShakeMask;
              uniform sampler2D uGlowMask;

              uniform float uTime;
              uniform float uAlpha;
              uniform vec3 uColor;

              uniform float uHasWater;
              uniform float uWaterSpeed;
              uniform float uWaterStrength;
              uniform float uWaterScale;

              uniform float uHasShake;
              uniform float uShakeSpeed;
              uniform float uShakeStrength;

              uniform float uHasGlow;
              uniform float uGlowSpeed;
              uniform float uGlowStrength;
              uniform float uGodrays;

              uniform float uScanlines;
              uniform float uFilmGrain;

              float hash(vec2 p) {
                return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
              }

              void main() {
                vec2 uv = vUv;

                // 1. Masked Water Waves / Ripple / Flow
                if (uHasWater > 0.5) {
                  float wMask = texture2D(uWaterMask, uv).r;
                  if (wMask > 0.01) {
                    float t = uTime * uWaterSpeed;
                    float waveX = sin(uv.y * uWaterScale + t * 2.2) * 0.65 + sin(uv.x * uWaterScale * 0.5 - t * 1.4) * 0.35;
                    float waveY = cos(uv.x * uWaterScale * 0.75 + t * 1.8) * 0.6 + sin(uv.y * uWaterScale * 1.3 + t * 2.6) * 0.4;
                    uv += vec2(waveX, waveY) * uWaterStrength * wMask;
                  }
                }

                // 2. Masked Foliage / Cloth / Object Shake & Swing
                if (uHasShake > 0.5) {
                  vec4 sTex = texture2D(uShakeMask, vUv);
                  float sMask = max(sTex.r, sTex.g);
                  if (sMask > 0.01) {
                    float t = uTime * uShakeSpeed;
                    float dx = sin(t + vUv.y * 5.0 + vUv.x * 3.0) * 0.65 + sin(t * 1.7 + vUv.x * 7.0) * 0.35;
                    float dy = cos(t * 0.85 + vUv.x * 4.0) * 0.5;
                    uv += vec2(dx, dy) * uShakeStrength * sMask;
                  }
                }

                vec2 clampedUv = clamp(uv, vec2(0.001), vec2(0.999));
                vec4 col = texture2D(uTex, clampedUv);
                col.rgb *= uColor;

                // 3. Masked Pulse / Shine / Godrays
                if (uHasGlow > 0.5) {
                  float gMask = texture2D(uGlowMask, vUv).r;
                  float pulse = 0.5 + 0.5 * sin(uTime * uGlowSpeed);
                  float boost = gMask * uGlowStrength * (0.35 + 0.65 * pulse);
                  col.rgb += col.rgb * boost + vec3(0.04, 0.05, 0.07) * boost;
                }

                if (uGodrays > 0.5) {
                  float rayAngle = vUv.x * 14.0 + vUv.y * 6.0;
                  float ray = pow(0.5 + 0.5 * sin(rayAngle + uTime * 0.45), 4.0) * smoothstep(0.0, 0.9, 1.0 - vUv.y);
                  col.rgb += vec3(0.95, 0.90, 0.78) * ray * 0.09;
                }

                // 4. Optional CRT Scanlines
                if (uScanlines > 0.5) {
                  float scan = 0.94 + 0.06 * sin(vUv.y * 900.0 + uTime * 4.0);
                  col.rgb *= scan;
                }

                // 5. Optional Subtle Film Grain
                if (uFilmGrain > 0.5) {
                  float grain = (hash(vUv * 512.0 + fract(uTime) * 37.0) - 0.5) * 0.035;
                  col.rgb += grain;
                }

                gl_FragColor = vec4(col.rgb, col.a * uAlpha);
              }
            `;

            const prog = createProgram(vsSource, fsSource);
            gl.useProgram(prog);

            const quadBuf = gl.createBuffer();
            gl.bindBuffer(gl.ARRAY_BUFFER, quadBuf);
            gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([
              -1, -1,  0, 1,
               1, -1,  1, 1,
              -1,  1,  0, 0,
               1,  1,  1, 0
            ]), gl.STATIC_DRAW);

            const aPos = gl.getAttribLocation(prog, 'aPos');
            const aUv = gl.getAttribLocation(prog, 'aUv');
            gl.enableVertexAttribArray(aPos);
            gl.vertexAttribPointer(aPos, 2, gl.FLOAT, false, 16, 0);
            gl.enableVertexAttribArray(aUv);
            gl.vertexAttribPointer(aUv, 2, gl.FLOAT, false, 16, 8);

            const U = {};
            [
              'uCenter', 'uHalfSize', 'uRotation', 'uViewport',
              'uTex', 'uWaterMask', 'uShakeMask', 'uGlowMask',
              'uTime', 'uAlpha', 'uColor',
              'uHasWater', 'uWaterSpeed', 'uWaterStrength', 'uWaterScale',
              'uHasShake', 'uShakeSpeed', 'uShakeStrength',
              'uHasGlow', 'uGlowSpeed', 'uGlowStrength', 'uGodrays',
              'uScanlines', 'uFilmGrain'
            ].forEach(name => { U[name] = gl.getUniformLocation(prog, name); });

            function makeTexture(img, defaultPixel) {
              const tex = gl.createTexture();
              gl.bindTexture(gl.TEXTURE_2D, tex);
              gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
              gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
              gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
              gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
              if (img) {
                gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, img);
              } else {
                gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(defaultPixel));
              }
              return tex;
            }

            const whiteTex = makeTexture(null, [255, 255, 255, 255]);
            const blackTex = makeTexture(null, [0, 0, 0, 255]);

            // -----------------------------------------------------------------
            // Load Manifest & Scene JSON
            // -----------------------------------------------------------------
            const manifest = await fetchJSON('_walle_scene_manifest.json');
            if (!manifest) return;
            const scene = await fetchJSON(manifest.sceneJSON);
            if (!scene) return;
            const texMap = manifest.textures || {};
            const puppetsMap = manifest.puppets || {};

            const ortho = (scene.general && scene.general.orthogonalprojection) || { width: 1920, height: 1080 };
            const sceneW = Math.max(1, Number(ortho.width) || 1920);
            const sceneH = Math.max(1, Number(ortho.height) || 1080);
            const parallaxEnabled = scene.general ? Boolean(scene.general.cameraparallax ?? true) : true;
            const parallaxAmount = Number(scene.general?.cameraparallaxamount ?? 0.35);

            // Ambient Audio
            for (const audioPath of (manifest.audioFiles || [])) {
              const audio = new Audio(audioPath);
              audio.loop = true;
              audio.muted = true;
              audio.volume = 0.6;
              document.body.appendChild(audio);
              state.audioElements.push(audio);
              if (!state.paused) audio.play().catch(() => {});
            }

            // Parse Image Layers & Particle Systems
            const imageLayers = [];
            const particleSystems = [];

            for (const obj of (scene.objects || [])) {
              // IMAGE LAYER
              if (obj.image) {
                const model = await fetchJSON('_unpacked/' + obj.image);
                const matPath = model && model.material ? '_unpacked/' + model.material : null;
                const mat = matPath ? await fetchJSON(matPath) : null;
                const pass = mat && mat.passes && mat.passes[0];
                const texName = pass && pass.textures && pass.textures[0];
                const texURL = resolveTexURL(texName, texMap);
                const img = await loadImage(texURL);
                if (!img) continue;

                const glTex = makeTexture(img);
                const origin = parseVec(obj.origin, [sceneW * 0.5, sceneH * 0.5, 0]);
                const size = parseVec(obj.size, [img.naturalWidth || sceneW, img.naturalHeight || sceneH]);
                const scale = parseVec(obj.scale, [1, 1, 1]);
                const angles = parseVec(obj.angles, [0, 0, 0]);
                const parallax = parseVec(obj.parallaxDepth, [1, 1]);
                const blending = (pass && pass.blending) ? String(pass.blending).toLowerCase() : 'translucent';

                // Inspect Effects & Masks
                let hasWater = false, waterMaskTex = whiteTex, waterSpeed = 1.2, waterStrength = 0.0045, waterScale = 32.0;
                let hasShake = false, shakeMaskTex = whiteTex, shakeSpeed = 1.6, shakeStrength = 0.0038;
                let hasGlow = false, glowMaskTex = whiteTex, glowSpeed = 1.8, glowStrength = 0.45;
                let hasSpin = false, spinSpeed = 0.35;
                let godrays = false, scanlines = false, filmGrain = false;

                for (const eff of (obj.effects || [])) {
                  if (eff.visible === false) continue;
                  const f = String(eff.file || '').toLowerCase();
                  const p0 = eff.passes && eff.passes[0];
                  const vals = (p0 && p0.constantshadervalues) || {};

                  // Find mask texture attached to this effect pass
                  let maskTex = null;
                  if (eff.passes) {
                    for (const ep of eff.passes) {
                      for (const t of (ep.textures || [])) {
                        if (t && String(t).toLowerCase().includes('mask')) {
                          const mURL = resolveTexURL(t, texMap);
                          const mImg = await loadImage(mURL);
                          if (mImg) { maskTex = makeTexture(mImg); break; }
                        }
                      }
                      if (maskTex) break;
                    }
                  }

                  if (f.includes('waterripple') || f.includes('waterwaves') || f.includes('waterflow')) {
                    hasWater = true;
                    if (maskTex) waterMaskTex = maskTex;
                    waterSpeed = Math.max(0.4, Math.min(3.0, parseNum(vals.speed ?? vals.ui_editor_properties_speed, 1.3)));
                    waterStrength = Math.max(0.0018, Math.min(0.012, parseNum(vals.strength ?? vals.ui_editor_properties_strength, 0.0045) * 0.05 || 0.0045));
                    waterScale = Math.max(14.0, Math.min(60.0, parseNum(vals.scale ?? vals.ui_editor_properties_scale, 28.0)));
                  } else if (f.includes('shake') || f.includes('swing') || f.includes('foliage')) {
                    hasShake = true;
                    if (maskTex) shakeMaskTex = maskTex;
                    shakeSpeed = Math.max(0.5, Math.min(3.5, parseNum(vals.speed ?? vals.ui_editor_properties_speed, 1.6)));
                    shakeStrength = Math.max(0.0015, Math.min(0.009, 0.0038));
                  } else if (f.includes('spin')) {
                    hasSpin = true;
                    spinSpeed = parseNum(vals.speed ?? vals.ui_editor_properties_speed, 0.35);
                  } else if (f.includes('pulse') || f.includes('shine')) {
                    hasGlow = true;
                    if (maskTex) glowMaskTex = maskTex;
                    glowSpeed = Math.max(0.5, Math.min(4.0, parseNum(vals.speed ?? vals.ui_editor_properties_speed, 1.8)));
                    glowStrength = 0.42;
                  } else if (f.includes('godrays')) {
                    godrays = true;
                  } else if (f.includes('crt') || f.includes('scan')) {
                    scanlines = true;
                  } else if (f.includes('filmgrain')) {
                    filmGrain = true;
                  }
                }

                // Resolve optional puppet animations (.mdl MDLA keyframes + animationlayers)
                const puppetAnimLayers = [];
                if (model && model.puppet && Array.isArray(obj.animationlayers)) {
                  const puppetKey = String(model.puppet).replace(/\\\\/g, '/').toLowerCase();
                  const puppetData = puppetsMap[puppetKey];
                  const animDict = puppetData && puppetData.animations ? puppetData.animations : null;
                  if (animDict) {
                    for (const al of obj.animationlayers) {
                      const animIdKey = String(al.animation ?? '');
                      const anim = animDict[animIdKey] || Object.values(animDict)[0];
                      if (anim && Array.isArray(anim.frames) && anim.frames.length > 0) {
                        puppetAnimLayers.push({
                          layerDef: al,
                          anim,
                          frameCursor: 0
                        });
                      }
                    }
                  }
                }

                imageLayers.push({
                  obj, glTex, origin, size, scale, angles, parallax, blending,
                  puppetAnimLayers,
                  hasWater, waterMaskTex, waterSpeed, waterStrength, waterScale,
                  hasShake, shakeMaskTex, shakeSpeed, shakeStrength,
                  hasGlow, glowMaskTex, glowSpeed, glowStrength,
                  hasSpin, spinSpeed, godrays, scanlines, filmGrain
                });
              }
              // PARTICLE LAYER
              else if (obj.particle) {
                const pFile = String(obj.particle).toLowerCase();
                const pData = await fetchJSON('_unpacked/' + obj.particle);
                const origin = parseVec(obj.origin, [sceneW * 0.5, sceneH * 0.5, 0]);
                const scale = parseVec(obj.scale, [1, 1, 1]);
                const inst = obj.instanceoverride || {};

                let preset = 'dust';
                if (pFile.includes('rain') || pFile.includes('splash')) preset = 'rain';
                else if (pFile.includes('firefl')) preset = 'fireflies';
                else if (pFile.includes('ember') || pFile.includes('torch')) preset = 'embers';
                else if (pFile.includes('fog') || pFile.includes('vapor')) preset = 'fog';
                else if (pFile.includes('light_shaft')) preset = 'shafts';
                else if (pFile.includes('lightning')) preset = 'lightning';
                else if (pFile.includes('powerup')) preset = 'powerup';

                // Default particle palette per preset
                const defaultColors = {
                  fireflies: [0.65, 0.95, 0.55],
                  embers:    [1.00, 0.48, 0.16],
                  rain:      [0.72, 0.85, 1.00],
                  fog:       [0.55, 0.72, 0.65],
                  shafts:    [1.00, 0.94, 0.78],
                  lightning: [0.76, 0.90, 1.00],
                  powerup:   [0.35, 0.82, 1.00],
                  dust:      [0.78, 0.88, 1.00]
                };

                const baseColor = parseVec(inst.colorn || inst.color, defaultColors[preset] || [0.8, 0.9, 1.0]);
                const baseCount = preset === 'fog' ? 10
                  : preset === 'shafts' ? 6
                  : preset === 'lightning' ? 2
                  : preset === 'rain' ? 110
                  : preset === 'embers' ? 55
                  : preset === 'fireflies' ? 42
                  : 48;

                const particles = [];
                for (let i = 0; i < baseCount; i++) {
                  particles.push({
                    x: Math.random(),
                    y: Math.random(),
                    vx: (Math.random() - 0.5) * 0.04,
                    vy: preset === 'rain' ? (0.55 + Math.random() * 0.65)
                      : preset === 'embers' ? -(0.06 + Math.random() * 0.12)
                      : preset === 'fog' ? (Math.random() - 0.5) * 0.015
                      : (Math.random() - 0.5) * 0.03,
                    r: 0.4 + Math.random() * 0.9,
                    phase: Math.random() * Math.PI * 2,
                    life: Math.random()
                  });
                }

                particleSystems.push({
                  obj, pData, preset, origin, scale, inst, baseColor, particles,
                  nextBolt: 2.0 + Math.random() * 5.0,
                  boltAlpha: 0,
                  boltX: 0.5
                });
              }
            }

            // -----------------------------------------------------------------
            // Resize & Coordinate Mapping (Aspect-Fill Cover)
            // -----------------------------------------------------------------
            function resize() {
              const dpr = Math.min(window.devicePixelRatio || 1, 2);
              const w = Math.max(window.innerWidth, 1);
              const h = Math.max(window.innerHeight, 1);
              glCanvas.width = Math.floor(w * dpr);
              glCanvas.height = Math.floor(h * dpr);
              fxCanvas.width = Math.floor(w * dpr);
              fxCanvas.height = Math.floor(h * dpr);
              gl.viewport(0, 0, glCanvas.width, glCanvas.height);
              if (state.paused) renderOnce(0);
            }
            window.addEventListener('resize', resize);
            resize();

            function renderOnce(dt) {
              const w = glCanvas.width;
              const h = glCanvas.height;

              // Cover scale: fill viewport cleanly with slight overscan for parallax
              const overscan = parallaxEnabled ? 1.035 : 1.0;
              const scaleX = w / sceneW;
              const scaleY = h / sceneH;
              const coverScale = Math.max(scaleX, scaleY) * overscan;
              const offsetX = (w - sceneW * coverScale) * 0.5;
              const offsetY = (h - sceneH * coverScale) * 0.5;

              // 1. Render WebGL2 Image Layers
              gl.clearColor(0.015, 0.02, 0.03, 1.0);
              gl.clear(gl.COLOR_BUFFER_BIT);
              gl.enable(gl.BLEND);
              gl.useProgram(prog);
              gl.uniform2f(U.uViewport, w, h);
              gl.uniform1f(U.uTime, state.elapsed);

              const maxParallaxPx = Math.min(w, h) * 0.018 * Math.min(1.5, Math.max(0.2, parallaxAmount));

              for (const L of imageLayers) {
                if (!parseBool(L.obj.visible, true)) continue;
                const alpha = Math.max(0, Math.min(1, parseNum(L.obj.alpha, 1.0)));
                if (alpha <= 0.001) continue;

                const col = parseVec(L.obj.color, [1, 1, 1]);
                const px = parallaxEnabled ? -state.smoothNx * maxParallaxPx * (L.parallax[0] || 1) : 0;
                const py = parallaxEnabled ? -state.smoothNy * maxParallaxPx * (L.parallax[1] || 1) : 0;

                // Evaluate Wallpaper Engine puppet animation layers (floating spaceman, bags, cans, etc.)
                let animDx = 0, animDy = 0, animRot = 0, animSx = 1, animSy = 1;
                for (const pal of (L.puppetAnimLayers || [])) {
                  if (!parseBool(pal.layerDef.visible, true)) continue;
                  const frames = pal.anim.frames;
                  const n = frames.length;
                  if (n === 0) continue;

                  const rate = Math.max(0.0, parseNum(pal.layerDef.rate, 1.0));
                  const blend = Math.max(0.0, Math.min(1.0, parseNum(pal.layerDef.blend, 1.0)));
                  const fps = Number(pal.anim.fps) || 30.0;

                  if (dt > 0) {
                    pal.frameCursor += dt * fps * rate;
                  }

                  let fPos = 0;
                  if (n > 1) {
                    const maxIdx = n - 1;
                    if (pal.anim.mode === 'mirror') {
                      const period = maxIdx * 2;
                      const m = ((pal.frameCursor % period) + period) % period;
                      fPos = m <= maxIdx ? m : (period - m);
                    } else if (pal.anim.mode === 'single') {
                      fPos = Math.min(maxIdx, pal.frameCursor);
                    } else {
                      fPos = ((pal.frameCursor % maxIdx) + maxIdx) % maxIdx;
                    }
                  }

                  const i0 = Math.floor(fPos);
                  const i1 = Math.min(n - 1, i0 + 1);
                  const frac = fPos - i0;
                  const a = frames[i0];
                  const b = frames[i1];

                  const dx = a[0] + (b[0] - a[0]) * frac;
                  const dy = a[1] + (b[1] - a[1]) * frac;
                  const rz = a[2] + (b[2] - a[2]) * frac;
                  const sx = a[3] + (b[3] - a[3]) * frac;
                  const sy = a[4] + (b[4] - a[4]) * frac;

                  animDx += dx * blend;
                  animDy += dy * blend;
                  animRot += rz * blend;
                  animSx *= (1.0 + (sx - 1.0) * blend);
                  animSy *= (1.0 + (sy - 1.0) * blend);
                }

                const layerScaleX = Math.abs(L.scale[0] || 1);
                const layerScaleY = Math.abs(L.scale[1] || 1);
                const cx = offsetX + (L.origin[0] + animDx * layerScaleX) * coverScale + px;
                const cy = offsetY + (L.origin[1] + animDy * layerScaleY) * coverScale + py;
                const hw = (L.size[0] * layerScaleX * animSx * coverScale) * 0.5;
                const hh = (L.size[1] * layerScaleY * animSy * coverScale) * 0.5;
                const rot = (L.angles[2] || 0) + animRot + (L.hasSpin ? state.elapsed * L.spinSpeed : 0);

                if (L.blending === 'additive') {
                  gl.blendFunc(gl.SRC_ALPHA, gl.ONE);
                } else {
                  gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
                }

                gl.uniform2f(U.uCenter, cx, cy);
                gl.uniform2f(U.uHalfSize, hw, hh);
                gl.uniform1f(U.uRotation, rot);
                gl.uniform1f(U.uAlpha, alpha);
                gl.uniform3f(U.uColor, col[0] ?? 1, col[1] ?? 1, col[2] ?? 1);

                gl.uniform1f(U.uHasWater, L.hasWater ? 1.0 : 0.0);
                gl.uniform1f(U.uWaterSpeed, L.waterSpeed);
                gl.uniform1f(U.uWaterStrength, L.waterStrength);
                gl.uniform1f(U.uWaterScale, L.waterScale);

                gl.uniform1f(U.uHasShake, L.hasShake ? 1.0 : 0.0);
                gl.uniform1f(U.uShakeSpeed, L.shakeSpeed);
                gl.uniform1f(U.uShakeStrength, L.shakeStrength);

                gl.uniform1f(U.uHasGlow, L.hasGlow ? 1.0 : 0.0);
                gl.uniform1f(U.uGlowSpeed, L.glowSpeed);
                gl.uniform1f(U.uGlowStrength, L.glowStrength);
                gl.uniform1f(U.uGodrays, L.godrays ? 1.0 : 0.0);

                gl.uniform1f(U.uScanlines, L.scanlines ? 1.0 : 0.0);
                gl.uniform1f(U.uFilmGrain, L.filmGrain ? 1.0 : 0.0);

                gl.activeTexture(gl.TEXTURE0);
                gl.bindTexture(gl.TEXTURE_2D, L.glTex);
                gl.uniform1i(U.uTex, 0);

                gl.activeTexture(gl.TEXTURE1);
                gl.bindTexture(gl.TEXTURE_2D, L.hasWater ? L.waterMaskTex : blackTex);
                gl.uniform1i(U.uWaterMask, 1);

                gl.activeTexture(gl.TEXTURE2);
                gl.bindTexture(gl.TEXTURE_2D, L.hasShake ? L.shakeMaskTex : blackTex);
                gl.uniform1i(U.uShakeMask, 2);

                gl.activeTexture(gl.TEXTURE3);
                gl.bindTexture(gl.TEXTURE_2D, L.hasGlow ? L.glowMaskTex : blackTex);
                gl.uniform1i(U.uGlowMask, 3);

                gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
              }

              // 2. Render Animated Particle Overlay
              fxCtx.clearRect(0, 0, w, h);
              const dpr = Math.min(window.devicePixelRatio || 1, 2);

              for (const sys of particleSystems) {
                if (!parseBool(sys.obj.visible, true)) continue;
                const sysAlpha = Math.max(0, Math.min(1, parseNum(sys.inst.alpha, 0.85)));
                if (sysAlpha <= 0.01) continue;

                const sizeMult = Math.max(0.15, Math.min(4.0, parseNum(sys.inst.size, 1.0)));
                const speedMult = Math.max(0.05, Math.min(4.0, parseNum(sys.inst.speed, 1.0)));
                const col = parseVec(sys.inst.colorn || sys.inst.color, sys.baseColor);
                const r = Math.round(Math.max(0, Math.min(1, col[0] > 1 ? col[0] / 255 : col[0])) * 255);
                const g = Math.round(Math.max(0, Math.min(1, col[1] > 1 ? col[1] / 255 : col[1])) * 255);
                const b = Math.round(Math.max(0, Math.min(1, col[2] > 1 ? col[2] / 255 : col[2])) * 255);

                fxCtx.save();
                fxCtx.globalCompositeOperation = (sys.preset === 'fog') ? 'screen' : 'lighter';

                if (sys.preset === 'lightning') {
                  sys.nextBolt -= dt;
                  if (sys.nextBolt <= 0) {
                    sys.boltAlpha = 0.85;
                    sys.boltX = 0.15 + Math.random() * 0.7;
                    sys.nextBolt = 3.5 + Math.random() * 7.5;
                  }
                  if (sys.boltAlpha > 0.01) {
                    sys.boltAlpha = Math.max(0, sys.boltAlpha - dt * 3.8);
                    fxCtx.strokeStyle = `rgba(${r},${g},${b},${(sys.boltAlpha * sysAlpha).toFixed(3)})`;
                    fxCtx.lineWidth = 2.2 * dpr;
                    fxCtx.beginPath();
                    let bx = sys.boltX * w;
                    let by = 0;
                    fxCtx.moveTo(bx, by);
                    for (let seg = 1; seg <= 10; seg++) {
                      bx += (Math.sin(seg * 13.7 + sys.boltX * 50) * 45) * dpr;
                      by = (seg / 10) * h * 0.72;
                      fxCtx.lineTo(bx, by);
                    }
                    fxCtx.stroke();
                  }
                  fxCtx.restore();
                  continue;
                }

                if (sys.preset === 'shafts') {
                  for (let i = 0; i < sys.particles.length; i++) {
                    const pt = sys.particles[i];
                    const pulse = 0.35 + 0.65 * (0.5 + 0.5 * Math.sin(state.elapsed * 0.55 + pt.phase));
                    const x0 = (0.1 + (i / sys.particles.length) * 0.8) * w;
                    const grad = fxCtx.createLinearGradient(x0, 0, x0 + w * 0.14, h * 0.85);
                    grad.addColorStop(0, `rgba(${r},${g},${b},${(0.11 * pulse * sysAlpha).toFixed(3)})`);
                    grad.addColorStop(1, `rgba(${r},${g},${b},0)`);
                    fxCtx.fillStyle = grad;
                    fxCtx.beginPath();
                    fxCtx.moveTo(x0 - 30 * dpr, 0);
                    fxCtx.lineTo(x0 + 55 * dpr, 0);
                    fxCtx.lineTo(x0 + w * 0.18, h * 0.9);
                    fxCtx.lineTo(x0 + w * 0.04, h * 0.9);
                    fxCtx.closePath();
                    fxCtx.fill();
                  }
                  fxCtx.restore();
                  continue;
                }

                for (const pt of sys.particles) {
                  if (dt > 0) {
                    if (sys.preset === 'fireflies' || sys.preset === 'dust' || sys.preset === 'powerup') {
                      pt.x += (pt.vx + Math.sin(state.elapsed * 0.7 + pt.phase) * 0.015) * dt * speedMult;
                      pt.y += (pt.vy + Math.cos(state.elapsed * 0.6 + pt.phase) * 0.012) * dt * speedMult;
                    } else if (sys.preset === 'rain') {
                      pt.x -= 0.08 * dt * speedMult;
                      pt.y += pt.vy * dt * speedMult;
                    } else if (sys.preset === 'embers') {
                      pt.x += (Math.sin(state.elapsed * 1.4 + pt.phase) * 0.03) * dt * speedMult;
                      pt.y += pt.vy * dt * speedMult;
                    } else if (sys.preset === 'fog') {
                      pt.x += (0.012 + pt.vx * 0.4) * dt * speedMult;
                    }

                    if (pt.x < -0.1) pt.x = 1.1;
                    if (pt.x > 1.1) pt.x = -0.1;
                    if (pt.y < -0.1) pt.y = 1.1;
                    if (pt.y > 1.1) pt.y = -0.05;
                  }

                  const px = pt.x * w - state.smoothNx * 14 * dpr;
                  const py = pt.y * h - state.smoothNy * 10 * dpr;
                  const twinkle = 0.45 + 0.55 * Math.sin(state.elapsed * 2.1 + pt.phase * 4.0);

                  if (sys.preset === 'rain') {
                    const len = (18 + pt.r * 22) * dpr * sizeMult;
                    fxCtx.strokeStyle = `rgba(${r},${g},${b},${(0.28 * sysAlpha).toFixed(3)})`;
                    fxCtx.lineWidth = 1.1 * dpr;
                    fxCtx.beginPath();
                    fxCtx.moveTo(px, py);
                    fxCtx.lineTo(px - len * 0.14, py + len);
                    fxCtx.stroke();
                  } else if (sys.preset === 'fog') {
                    const rad = (190 + pt.r * 160) * dpr * sizeMult;
                    const grad = fxCtx.createRadialGradient(px, py, 0, px, py, rad);
                    grad.addColorStop(0, `rgba(${r},${g},${b},${(0.11 * sysAlpha).toFixed(3)})`);
                    grad.addColorStop(1, `rgba(${r},${g},${b},0)`);
                    fxCtx.fillStyle = grad;
                    fxCtx.beginPath();
                    fxCtx.arc(px, py, rad, 0, Math.PI * 2);
                    fxCtx.fill();
                  } else {
                    const rad = (sys.preset === 'fireflies' ? 7.5 : sys.preset === 'embers' ? 5.5 : 4.5) * pt.r * dpr * sizeMult;
                    const grad = fxCtx.createRadialGradient(px, py, 0, px, py, rad);
                    grad.addColorStop(0, `rgba(255,255,255,${(0.75 * twinkle * sysAlpha).toFixed(3)})`);
                    grad.addColorStop(0.35, `rgba(${r},${g},${b},${(0.55 * twinkle * sysAlpha).toFixed(3)})`);
                    grad.addColorStop(1, `rgba(${r},${g},${b},0)`);
                    fxCtx.fillStyle = grad;
                    fxCtx.beginPath();
                    fxCtx.arc(px, py, rad, 0, Math.PI * 2);
                    fxCtx.fill();
                  }
                }

                fxCtx.restore();
              }
            }

            function scheduleFrame() {
              if (state.paused || state.rafId !== null) return;
              state.rafId = requestAnimationFrame(tick);
            }

            function tick(now) {
              state.rafId = null;
              if (state.paused) return;
              const dt = Math.min((now - state.lastTime) / 1000, 0.05);
              state.lastTime = now;
              state.elapsed += dt;

              const damp = 1.0 - Math.exp(-5.0 * dt);
              state.smoothNx += (state.targetNx - state.smoothNx) * damp;
              state.smoothNy += (state.targetNy - state.smoothNy) * damp;

              renderOnce(dt);
              scheduleFrame();
            }

            renderOnce(0);
            scheduleFrame();
          })();
          </script>
        </body>
        </html>
        """
    }
}
