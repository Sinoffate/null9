"""A line between the machines with a delay (arguments: ms each way, port, target ip, target port)."""
import asyncio, sys, socket
D, P, H, HP = float(sys.argv[1]) / 1000, int(sys.argv[2]), sys.argv[3], int(sys.argv[4])
async def one(r, w):
    q = asyncio.Queue(400); loop = asyncio.get_running_loop()
    async def rd():
        while (d := await r.read(65536)): await q.put((loop.time() + D, d))
        await q.put((loop.time() + D, b""))
    async def wr():
        while True:
            at, d = await q.get(); await asyncio.sleep(max(0, at - loop.time()))
            if not d: w.close(); return
            w.write(d); await w.drain()
    try: await asyncio.gather(rd(), wr())
    except OSError: w.close()
async def handle(r, w):
    try: r2, w2 = await asyncio.open_connection(H, HP)
    except OSError: w.close(); return
    for x in (w, w2): x.get_extra_info("socket").setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    await asyncio.gather(one(r, w2), one(r2, w))
async def main():
    async with await asyncio.start_server(handle, "10.77.0.1", P) as s: await s.serve_forever()
asyncio.run(main())
