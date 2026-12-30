// TRIAL ONLY (#627): reads the nonce at the end of every encrypted frame of both sizes.
//
// Two browsers without a key watch, one each size, and change places halfway. A frame ends with
// its nonce of 12 bytes, the length of that, and the slot of the key.
// Arguments: address, two tokens, LiveKit's web client, seconds.
const { chromium } = require('playwright');

function patch() {
  const Native = window.RTCPeerConnection;
  window.nonces = [];
  window.RTCPeerConnection = class extends Native {
    constructor(config, ...rest) {
      super({ ...config, encodedInsertableStreams: true }, ...rest);
      this.setConfiguration = (config) =>
        super.setConfiguration({ ...config, encodedInsertableStreams: true });
      this.addEventListener('track', ({ track, receiver }) => {
        const { readable, writable } = receiver.createEncodedStreams();
        const read = new TransformStream({
          transform(frame, out) {
            if (track.kind === 'video') {
              const end = [...new Uint8Array(frame.data).slice(-14)];
              const text = end.map((b) => b.toString(16).padStart(2, '0')).join('');
              window.nonces.push([text, frame.type, frame.data.byteLength, Date.now()]);
            }
            out.enqueue(frame);
          },
        });
        readable.pipeThrough(read).pipeTo(writable);
      });
    }
  };
}

async function main([url, first, second, client, seconds]) {
  const browser = await chromium.launch();
  const pages = [];
  for (const [token, quality] of [[first, 'LOW'], [second, 'HIGH']]) {
    const page = await browser.newPage();
    await page.evaluate(patch);
    await page.addScriptTag({ path: client });
    await page.evaluate(async ([url, token, quality]) => {
      const { Room, RoomEvent, VideoQuality } = LivekitClient;
      const room = (window.room = new Room({ adaptiveStream: false, dynacast: false }));
      window.choose = (quality) => window.publication.setVideoQuality(VideoQuality[quality]);
      room.on(RoomEvent.TrackSubscribed, (track, publication) => {
        window.publication = publication;
        window.choose(quality);
        document.body.append(track.attach());
      });
      await room.connect(url, token);
    }, [url, token, quality]);
    pages.push(page);
  }
  const half = () => new Promise((done) => setTimeout(done, (seconds * 1000) / 2));
  await half();
  await pages[0].evaluate(() => window.choose('HIGH'));
  await pages[1].evaluate(() => window.choose('LOW'));
  await half();
  const seen = [];
  for (const page of pages) seen.push(await page.evaluate(() => window.nonces));
  console.log(JSON.stringify(seen));
  await browser.close();
}

main(process.argv.slice(2));
