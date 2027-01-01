// One player in a call. The talker and the listener run in two browsers, because the echo
// removal of a shared one would take out the very sound that is measured.
const { ExternalE2EEKeyProvider, Room, RoomEvent, Track } = LivekitClient;
const WORKER = '/node_modules/livekit-client/dist/livekit-client.e2ee.worker.js';
const BITRATE = 128000;

let options;
let receiver; // Of the listener.
let sender; // Of the talker.
let peer;
const problems = [];

// The settings that the browser has no switch for go into the description of the call.
function tuned(sdp) {
  let result = sdp.replace(/^(a=fmtp:\d+ .*useinbandfec=1.*)$/gm, (line) => {
    const clean = line.replace(/;(stereo|sprop-stereo|cbr|maxaveragebitrate)=\d+/g, '');
    return `${clean};stereo=1;sprop-stereo=1;cbr=1;maxaveragebitrate=${BITRATE}`;
  });
  if (options.frame_ms === 10) {
    result = result.replace(/^(a=rtpmap:\d+ opus.*)$/gm, '$1\r\na=ptime:10');
  }
  return result;
}

const bare = ({ type, sdp }) => ({ type, sdp: sdp.replace(/^a=(candidate:|end-of-candidates).*\r\n/gm, '') });

const PlainConnection = window.RTCPeerConnection;
window.RTCPeerConnection = class extends PlainConnection {
  // The other side must not learn an address of this browser, or the two find a way around the
  // made-up network. It answers to where the packets come from instead.
  set onicecandidate(_) {}
  async createOffer(...given) {
    return bare(await super.createOffer(...given));
  }
  async createAnswer(...given) {
    return bare(await super.createAnswer(...given));
  }
  setRemoteDescription({ type, sdp }) {
    return super.setRemoteDescription({ type, sdp: tuned(sdp) });
  }
};

async function microphone() {
  const cleaning = options.cleaning;
  const stream = await navigator.mediaDevices.getUserMedia({
    audio: {
      channelCount: 2,
      echoCancellation: cleaning,
      noiseSuppression: cleaning,
      autoGainControl: cleaning,
      ...(options.small_buffers && { latency: 0 }),
    },
  });
  return stream.getAudioTracks()[0];
}

function listen(track, from) {
  receiver = from;
  if (options.no_waiting) receiver.jitterBufferTarget = 0;
  const element = document.createElement('audio');
  document.body.append(element);
  element.srcObject = new MediaStream([track]);
  return element.play();
}

async function throughServer({ url, token, key }) {
  const keyProvider = new ExternalE2EEKeyProvider();
  await keyProvider.setKey(key);
  const room = new Room({
    adaptiveStream: false,
    dynacast: false,
    encryption: { keyProvider, worker: new Worker(WORKER) },
  });
  await room.setE2EEEnabled(true);
  room.on(RoomEvent.EncryptionError, (error) => problems.push(String(error)));
  room.on(RoomEvent.TrackSubscribed, (track, publication) => {
    if (!publication.isEncrypted) problems.push('The sound is not encrypted');
    listen(track.mediaStreamTrack, track.receiver);
  });
  await room.connect(url, token);
  if (options.role !== 'talk') return;
  const publication = await room.localParticipant.publishTrack(await microphone(), {
    source: Track.Source.Microphone,
    audioPreset: { maxBitrate: BITRATE },
    forceStereo: true,
    dtx: false,
    red: false,
  });
  sender = publication.track.sender;
}

// The same encryption as in a call through the server, with LiveKit's own worker.
async function sealing(key) {
  const provider = new ExternalE2EEKeyProvider();
  await provider.setKey(key);
  const worker = new Worker(WORKER);
  worker.onmessage = ({ data }) => {
    if (data.kind === 'error') problems.push(String(data.data.error));
  };
  worker.postMessage({ kind: 'init', data: { keyProviderOptions: provider.getOptions(), loglevel: 4 } });
  worker.postMessage({ kind: 'enable', data: { enabled: true, participantIdentity: 'talker', local: true } });
  for (const { key: material, keyIndex } of provider.getKeys()) {
    worker.postMessage({ kind: 'setKey', data: { key: material, keyIndex, updateCurrentKeyIndex: true } });
  }
  return (kind) =>
    new RTCRtpScriptTransform(worker, { kind, participantIdentity: 'talker', trackId: 'sound', codec: 'opus', encrypted: true });
}

async function gathered() {
  while (peer.iceGatheringState !== 'complete') await new Promise((done) => setTimeout(done, 20));
  return peer.localDescription.sdp;
}

window.offer = async () => {
  const seal = await sealing(options.key);
  peer = new RTCPeerConnection();
  sender = peer.addTransceiver(await microphone(), {
    direction: 'sendonly',
    sendEncodings: [{ maxBitrate: BITRATE }],
  }).sender;
  sender.transform = seal('encode');
  await peer.setLocalDescription();
  return gathered();
};

window.answer = async (sdp) => {
  const seal = await sealing(options.key);
  peer = new RTCPeerConnection();
  peer.ontrack = ({ receiver: from, track }) => {
    from.transform = seal('decode');
    listen(track, from);
  };
  await peer.setRemoteDescription({ type: 'offer', sdp });
  await peer.setLocalDescription();
  return gathered();
};

window.accept = (sdp) => peer.setRemoteDescription({ type: 'answer', sdp });

window.start = async (given) => {
  options = given;
  if (options.server) await throughServer(options);
};

window.counts = async () => {
  const from = receiver ?? sender;
  if (!from) return null;
  const all = [...(await from.getStats()).values()];
  const rtp = all.find(({ type }) => type === 'inbound-rtp' || type === 'outbound-rtp');
  const source = all.find(({ type }) => type === 'media-source');
  const codec = all.find(({ id }) => id === rtp?.codecId);
  return {
    ...rtp,
    source,
    fmtp: codec?.sdpFmtpLine,
    problems,
    settings: sender?.track.getSettings(),
  };
};
