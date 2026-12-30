package trial.places;
import android.app.Activity; import android.media.AudioManager; import android.os.Bundle; import android.util.Log;
import java.nio.*; import java.util.*; import java.util.concurrent.*; import java.util.concurrent.atomic.*;
import org.webrtc.*; import org.webrtc.audio.JavaAudioDeviceModule;

public class Trial extends Activity {
  static final int[] DEGREES = {-90, 0, 90};
  static void say(String s) { Log.i("PLACES", s); }
  static class Ear {
    final float[] past = new float[64]; int at; double wait, b0, b1, a1, x1, y1;
    Ear(double deg) { double t = Math.toRadians(deg), r = .0875, c = 343, rate = 48000;
      wait = (t < Math.PI / 2 ? r / c * (1 - Math.cos(t)) : r / c * (1 + t - Math.PI / 2)) * rate;
      double al = 1.05 + .95 * Math.cos(t / Math.toRadians(150) * Math.PI), w = c / r, k = 2 * rate;
      b0 = (al * k + 2 * w) / (k + 2 * w); b1 = (2 * w - al * k) / (k + 2 * w); a1 = (2 * w - k) / (k + 2 * w); }
    float next(float x) { past[at & 63] = x; int w = (int) wait; double f = wait - w;
      double d = past[(at - w) & 63] * (1 - f) + past[(at - w - 1) & 63] * f; at++;
      double y = b0 * d + b1 * x1 - a1 * y1; x1 = d; y1 = y; return (float) y; }
  }
  static short clip(float v) { return (short) Math.max(-32768, Math.min(32767, v)); }
  volatile int speaking = -1; volatile boolean on = true;
  final AtomicLong work = new AtomicLong(), frames = new AtomicLong(), silent = new AtomicLong();
  final Set<String> seen = ConcurrentHashMap.newKeySet();
  // What went to the speaker.
  final Object lock = new Object(); double[] sum = new double[2]; long count; long played; int channels; boolean quiet = true; long quietFor;
  final List<Double> onsets = new ArrayList<>();
  long made;

  @Override protected void onCreate(Bundle b) { super.onCreate(b); new Thread(() -> { try { run(getIntent().getStringExtra("mode"), getIntent().getBooleanExtra("stereo", true)); } catch (Throwable t) { Log.e("PLACES", "failed", t); say("DONE " + getIntent().getStringExtra("tag") + " failed " + t); } }).start(); }

  class Place implements AudioTrackSink { final Ear l, r; Place(int i) { l = new Ear(Math.abs(DEGREES[i] + 90)); r = new Ear(Math.abs(DEGREES[i] - 90)); }
    public void onData(ByteBuffer d, int bits, int rate, int ch, int n, long ms) {
      seen.add("voice " + rate + " Hz " + ch + " ch " + bits + " bits, writable " + !d.isReadOnly() + ", direct " + d.isDirect());
      long t = System.nanoTime(); ShortBuffer s = d.order(ByteOrder.nativeOrder()).asShortBuffer(); short[] x = new short[n * ch]; s.get(x);
      boolean zero = true; for (short v : x) if (v != 0) { zero = false; break; }
      if (zero) { silent.incrementAndGet(); return; }
      if (ch != 2 || d.isReadOnly() || !on) return;
      for (int k = 0; k < n; k++) { float v = (x[2 * k] + x[2 * k + 1]) / 2f; x[2 * k] = clip(l.next(v)); x[2 * k + 1] = clip(r.next(v)); }
      s.position(0); s.put(x); work.addAndGet(System.nanoTime() - t); frames.incrementAndGet(); } }

  static abstract class Obs implements PeerConnection.Observer {
    public void onSignalingChange(PeerConnection.SignalingState s) {} public void onIceConnectionChange(PeerConnection.IceConnectionState s) { say("ice " + s); }
    public void onIceConnectionReceivingChange(boolean b) {} public void onIceGatheringChange(PeerConnection.IceGatheringState s) {}
    public void onIceCandidatesRemoved(IceCandidate[] c) {} public void onAddStream(MediaStream s) {} public void onRemoveStream(MediaStream s) {}
    public void onDataChannel(DataChannel d) {} public void onRenegotiationNeeded() {} }
  static class Sdp implements SdpObserver { final CompletableFuture<SessionDescription> f = new CompletableFuture<>();
    public void onCreateSuccess(SessionDescription s) { f.complete(s); } public void onSetSuccess() { f.complete(null); }
    public void onCreateFailure(String e) { f.completeExceptionally(new Exception(e)); } public void onSetFailure(String e) { f.completeExceptionally(new Exception(e)); } }

  void run(String mode, boolean stereo) throws Exception {
    say("START " + getIntent().getStringExtra("tag") + " mode " + mode + ", stereo output asked for " + stereo);
    ((AudioManager) getSystemService(AUDIO_SERVICE)).setMode(AudioManager.MODE_IN_COMMUNICATION);
    PeerConnectionFactory.initialize(PeerConnectionFactory.InitializationOptions.builder(getApplicationContext()).createInitializationOptions());
    JavaAudioDeviceModule.Builder ab = JavaAudioDeviceModule.builder(getApplicationContext()).setUseLowLatency(true).setOutputSampleRate(48000).setUseHardwareAcousticEchoCanceler(false).setUseHardwareNoiseSuppressor(false)
      .setAudioBufferCallback((buf, format, ch, rate, bytes, t) -> { ShortBuffer s = buf.order(ByteOrder.nativeOrder()).asShortBuffer(); int n = bytes / 2 / ch;
        for (int k = 0; k < n; k++) { double at = (made + k) / (double) rate, u = at % .25; double v = mode.equals("delay") ? (u < .03 ? 9000 * Math.sin(2 * Math.PI * 500 * u) : 0) : 6000 * Math.sin(2 * Math.PI * 1500 * at); for (int c = 0; c < ch; c++) s.put(k * ch + c, (short) v); }
        made += n; return t; })
      .setPlaybackSamplesReadyCallback(a -> { ShortBuffer s = ByteBuffer.wrap(a.getData()).order(ByteOrder.nativeOrder()).asShortBuffer(); int ch = a.getChannelCount(), n = s.remaining() / ch;
        synchronized (lock) { channels = ch; seen.add("speaker " + a.getSampleRate() + " Hz " + ch + " ch"); for (int k = 0; k < n; k++) { double p = 0; for (int c = 0; c < ch; c++) { double v = s.get(k * ch + c); sum[c] += v * v; p = Math.max(p, Math.abs(s.get(k * ch))); }
          if (p > 1500) { if (quietFor > a.getSampleRate() / 10) onsets.add((played + k) * 1000.0 / a.getSampleRate()); quietFor = 0; } else quietFor++; } played += n; count += n; } });
    if (stereo) ab.setUseStereoOutput(true);
    ExternalAudioProcessingFactory apf = new ExternalAudioProcessingFactory();
    if (mode.equals("hook")) apf.setRenderPreProcessing(new ExternalAudioProcessingFactory.AudioProcessing() { int ch;
      public void initialize(int r, int c) { ch = c; say("hook " + r + " Hz " + c + " ch"); } public void reset(int r) {}
      public void process(int bands, int n, ByteBuffer b) { if (seen.add("hook bands " + bands + " frames " + n + " capacity " + b.capacity())) say("hook bands " + bands + " frames " + n + " bytes " + b.capacity() + " channels " + ch); } });
    PeerConnectionFactory f = PeerConnectionFactory.builder().setAudioDeviceModule(ab.createAudioDeviceModule()).setAudioProcessingFactory(apf).createPeerConnectionFactory();
    PeerConnection[] pc = new PeerConnection[2]; List<IceCandidate>[] cs = new List[]{new CopyOnWriteArrayList<>(), new CopyOnWriteArrayList<>()}; Map<String, AudioTrack> got = new ConcurrentHashMap<>();
    for (int i = 0; i < 2; i++) { final int me = i; pc[i] = f.createPeerConnection(new PeerConnection.RTCConfiguration(new ArrayList<>()), new Obs() { public void onIceCandidate(IceCandidate c) { cs[me].add(c); }
      public void onAddTrack(RtpReceiver r, MediaStream[] s) { got.put(r.track().id(), (AudioTrack) r.track()); } }); }
    MediaConstraints mc = new MediaConstraints(); for (String k : new String[]{"googEchoCancellation", "googAutoGainControl", "googNoiseSuppression", "googHighpassFilter"}) mc.mandatory.add(new MediaConstraints.KeyValuePair(k, "false"));
    AudioSource src = f.createAudioSource(mc); AudioTrack[] sent = new AudioTrack[3];
    for (int i = 0; i < 3; i++) { sent[i] = f.createAudioTrack("voice" + i, src); sent[i].setEnabled(false); pc[0].addTrack(sent[i], Collections.singletonList("s" + i)); }
    Sdp s = new Sdp(); pc[0].createOffer(s, new MediaConstraints()); SessionDescription offer = s.f.get(10, TimeUnit.SECONDS);
    set(pc[0], true, offer); set(pc[1], false, offer); s = new Sdp(); pc[1].createAnswer(s, new MediaConstraints()); SessionDescription ans = s.f.get(10, TimeUnit.SECONDS);
    set(pc[1], true, new SessionDescription(ans.type, ans.description.replace("useinbandfec=1", "useinbandfec=1;stereo=1"))); set(pc[0], false, ans);
    Thread.sleep(1000); for (IceCandidate c : cs[0]) pc[1].addIceCandidate(c); for (IceCandidate c : cs[1]) pc[0].addIceCandidate(c);
    if (!mode.equals("plain") && !mode.equals("hook")) for (int i = 0; i < 3; i++) got.get("voice" + i).addSink(new Place(i));
    Thread.sleep(3000);
    if (mode.equals("delay")) { sent[0].setEnabled(true); Thread.sleep(6000);
      for (int turn = 0; turn < 6; turn++) { on = turn % 2 == 0; Thread.sleep(1000); synchronized (lock) { onsets.clear(); } Thread.sleep(4000); synchronized (lock) { StringBuilder o = new StringBuilder(); for (double d : onsets) o.append(String.format(Locale.US, "%.2f ", d % 250)); say((on ? "placed" : "plain ") + " starts at (ms in each 250): " + o); } } }
    else for (int i = 0; i < 3; i++) { sent[i].setEnabled(true); Thread.sleep(1500); synchronized (lock) { sum = new double[2]; count = 0; } Thread.sleep(1500);
      synchronized (lock) { say(String.format(Locale.US, "voice at %d: left %.0f right %.0f (%d channels)", DEGREES[i], Math.sqrt(sum[0] / Math.max(1, count)), Math.sqrt(sum[1] / Math.max(1, count)), channels)); } sent[i].setEnabled(false); Thread.sleep(700); }
    for (String x : seen) say(x);
    say(String.format(Locale.US, "work %.1f us a voice every 10 ms, silent frames %d", work.get() / 1000.0 / Math.max(1, frames.get()), silent.get())); say("DONE " + getIntent().getStringExtra("tag"));
  }
  void set(PeerConnection p, boolean local, SessionDescription d) throws Exception { Sdp s = new Sdp(); if (local) p.setLocalDescription(s, d); else p.setRemoteDescription(s, d); s.f.get(10, TimeUnit.SECONDS); }
}
