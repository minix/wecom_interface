zig ?= /data/bin/zig/zig

s:
	#${zig} build run
	#${zig} build run -Doptimize=ReleaseFast
	${zig} build -Dtarget=x86_64-linux -Doptimize=ReleaseSafe

