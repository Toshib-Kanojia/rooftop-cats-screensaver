// Canvas 2D surface for JavaScriptCore: no browser process or browser scheduler.
var atob = nativeDecodeBase64;
var performance = { now: nativeNow };
var console = { log: nativeLog, warn: nativeLog, error: nativeLog };
var window = { devicePixelRatio: 1, rooftopCatsNativeClock: true };
var innerWidth = 896, innerHeight = 504;
var location = { search: '' };
var __nativePixels = null, __nativeFrames = 0, __nativeResize = null;
var __nativeCanvas = {
  style: {},
  getContext: function (kind) {
    if(kind==='webgl2' && typeof nativeMetalAvailable!=='undefined' && nativeMetalAvailable)return {};
    if (kind !== '2d') return null;
    return {
      createImageData: function (width, height) {
        return { data: new Uint8ClampedArray(width * height * 4) };
      },
      putImageData: function (image) {
        __nativePixels = image.data;
        __nativeFrames++;
      }
    };
  }
};
var document = {
  visibilityState: 'visible',
  getElementById: function () { return __nativeCanvas; }
};
function addEventListener(type, callback) {
  if (type === 'resize') __nativeResize = callback;
}
function requestAnimationFrame() {
  throw new Error('The native scene must use the screensaver clock');
}
function __nativeSetViewport(width, height, scale) {
  innerWidth = Math.max(1, width);
  innerHeight = Math.max(1, height);
  window.devicePixelRatio = Math.max(1, scale);
  if (__nativeResize) __nativeResize();
}
function __nativePresentation() {
  var style = __nativeCanvas.style;
  var translation = /^translate3d\(([^,]+),([^,]+),/.exec(style.transform);
  return [parseFloat(translation[1]), parseFloat(translation[2]),
    parseFloat(style.width), parseFloat(style.height)];
}
function __nativeDiagnostics() {
  return { tick: tick, errors: loopErrors, frames: __nativeFrames, nativeClock: nativeClock,
    timeMode: timeMode, hour: HOUR, night: K, daylight: DL, tintCache: tintCache.size, spriteCache: spriteCache.size, tracks: RC_LIFE.tracks.length };
}
