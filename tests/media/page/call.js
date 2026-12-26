// Two people in one page hold a call through the server. Keeping both in one
// page gives the sent and received sound the same clock.
const { ExternalE2EEKeyProvider, Room, RoomEvent, Track } = LivekitClient;

const SETTLE_MS = 3000; // Lets the jitter buffer find its level.
const TAIL_MS = 1500; // Longer than any delay that is measured.

// Remember which outside servers the clients are told to contact.
const iceServers = new Set();
const NativePeerConnection = window.RTCPeerConnection;
window.RTCPeerConnection = class extends NativePeerConnection {
  constructor(config, ...rest) {
    super(config, ...rest);
    this.noteServers(config);
  }
  setConfiguration(config) {
    super.setConfiguration(config);
    this.noteServers(config);
  }
  // LiveKit has no setting for these two, so ask the encoder for them directly.
  setRemoteDescription(description) {
    const { constant, frame_ms: frame } = window.opus ?? {};
    let { sdp } = description;
    if (constant) sdp = sdp.replace(/^(a=fmtp:\d+ .*useinbandfec=1.*)$/gm, '$1;cbr=1');
    if (frame === 10) sdp = sdp.replace(/^(a=rtpmap:\d+ opus.*)$/gm, '$1\r\na=ptime:10');
    return super.setRemoteDescription({ type: description.type, sdp });
  }
  noteServers(config) {
    for (const server of config?.iceServers ?? []) {
      for (const url of [server.urls].flat()) iceServers.add(url);
    }
  }
};

async function join(url, token, key) {
  const options = { adaptiveStream: false, dynacast: false };
  if (key) {
    const keyProvider = new ExternalE2EEKeyProvider();
    const worker = new Worker('/node_modules/livekit-client/dist/livekit-client.e2ee.worker.js');
    options.encryption = { keyProvider, worker };
    await keyProvider.setKey(key);
  }
  const room = new Room(options);
  if (key) await room.setE2EEEnabled(true);
  const errors = [];
  room.on(RoomEvent.EncryptionError, (error) => errors.push(String(error)));
  return { room, errors, connect: () => room.connect(url, token) };
}

function within(ms, what, promise) {
  const late = new Promise((_, reject) =>
    setTimeout(() => reject(new Error(`${what} took longer than ${ms} ms`)), ms),
  );
  return Promise.race([promise, late]);
}

const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

async function stats(report) {
  const all = [...(await report).values()];
  const rtp = all.find((s) => s.type === 'inbound-rtp' || s.type === 'outbound-rtp');
  const codec = all.find((s) => s.id === rtp.codecId);
  return { ...rtp, codec: codec?.mimeType, fmtp: codec?.sdpFmtpLine };
}

function toBase64(samples) {
  const bytes = new Uint8Array(samples.buffer);
  let text = '';
  for (let i = 0; i < bytes.length; i += 32768) {
    text += String.fromCharCode(...bytes.subarray(i, i + 32768));
  }
  return btoa(text);
}

window.runCall = async ({ url, tokens, sound, profile, key }) => {
  window.opus = profile;
  const context = new AudioContext({ sampleRate: 48000, latencyHint: 'interactive' });
  await context.audioWorklet.addModule('/page/recorder.js');
  const response = await fetch(sound);
  const buffer = await context.decodeAudioData(await response.arrayBuffer());

  const source = new AudioBufferSourceNode(context, { buffer });
  const microphone = new MediaStreamAudioDestinationNode(context, {
    channelCount: profile.channels,
  });
  source.connect(microphone);

  const talker = await join(url, tokens[0], key);
  const listener = await join(url, tokens[1], key);
  const subscribed = new Promise((resolve) =>
    listener.room.on(RoomEvent.TrackSubscribed, (track) => resolve(track)),
  );
  await within(15000, 'Connecting', Promise.all([talker.connect(), listener.connect()]));

  await talker.room.localParticipant.publishTrack(microphone.stream.getAudioTracks()[0], {
    source: Track.Source.Microphone,
    audioPreset: { maxBitrate: profile.bitrate },
    forceStereo: profile.channels === 2,
    dtx: profile.silence_detection,
  });
  const track = await within(15000, 'Receiving the track', subscribed);
  // Chromium only decodes a remote track that is attached to a media element.
  const element = track.attach();
  element.muted = true;

  const recorder = new AudioWorkletNode(context, 'recorder', {
    numberOfInputs: 3,
    numberOfOutputs: 0,
  });
  const hear = (stream) => new MediaStreamAudioSourceNode(context, { mediaStream: stream });
  source.connect(recorder, 0, 0);
  hear(new MediaStream([track.mediaStreamTrack])).connect(recorder, 0, 1);
  // The same path without a call shows how much delay the test itself adds.
  hear(microphone.stream).connect(recorder, 0, 2);

  await wait(SETTLE_MS);
  const before = await stats(track.getRTCStatsReport());
  const ended = new Promise((resolve) => source.addEventListener('ended', resolve));
  source.start();
  await ended;
  await wait(TAIL_MS);
  const after = await stats(track.getRTCStatsReport());
  const sent = await stats(talker.room.localParticipant.audioTrackPublications
    .values().next().value.track.getRTCStatsReport());

  const blocks = await new Promise((resolve) => {
    recorder.port.onmessage = (event) => resolve(event.data);
    recorder.port.postMessage('stop');
  });
  const recording = [0, 1, 2].map((input) => {
    const whole = new Float32Array(blocks.length * 128);
    blocks.forEach((block, i) => whole.set(block[input], i * 128));
    return toBase64(whole);
  });
  const outcome = {
    recording,
    before,
    after,
    sent,
    encrypted: listener.room.remoteParticipants.values().next().value.isEncrypted,
    errors: [...talker.errors, ...listener.errors].slice(0, 5),
    iceServers: [...iceServers],
  };
  await Promise.all([talker.room.disconnect(), listener.room.disconnect()]);
  await context.close();
  return outcome;
};
