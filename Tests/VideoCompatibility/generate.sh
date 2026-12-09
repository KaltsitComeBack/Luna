#!/bin/bash
set -euo pipefail

# Run with an output directory on the test volume. FFmpeg and ffprobe are test tools.
if [[ $# -lt 1 || $# -gt 2 ]]; then
    echo "Usage: generate.sh <test-output-directory> [supplied-sample-directory]" >&2
    exit 2
fi
ffmpeg=${FFMPEG:-ffmpeg}
ffprobe=${FFPROBE:-ffprobe}
mkdir -p "$1/fixtures/generated" "$1/results"
root=$(cd "$1" && pwd)
generated="$root/fixtures/generated"
if [[ $# -eq 2 ]]; then
    mkdir -p "$root/fixtures/originals"
    for input in "$2/"*.{avi,flv,wmv,mp4}; do
        [[ -f "$input" ]] && cp -p "$input" "$root/fixtures/originals/"
    done
    cp -p "$2/sample-10s-640x360.flv" "$root/fixtures/originals/sample-uppercase.FLV"
fi

# A 120 ms white flash and an audible tone start together once per second.
audio="aevalsrc='0.35*sin(2*PI*880*t)*lt(mod(t,1),0.12)':s=48000"
make_video() {
    local name=$1
    shift
    "$ffmpeg" -nostdin -hide_banner -loglevel error -y \
        -f lavfi -i "testsrc2=size=640x360:rate=30,drawbox=x=0:y=0:w=120:h=72:color=white:t=fill:enable='lt(mod(t,1),0.12)'" \
        -f lavfi -i "$audio" \
        -t 10 -threads 2 "$@" "$generated/$name"
}
make_video asf-wmv1-wma2.wmv -c:v wmv1 -c:a wmav2
make_video asf-wmv2-wma2.wmv -c:v wmv2 -c:a wmav2
make_video isom-avc1-aac.mp4 -c:v libx264 -preset fast -g 30 -c:a aac -brand isom
make_video isom-hvc1-aac.mp4 -c:v libx265 -preset fast -x265-params 'pools=2:frame-threads=1:log-level=error' -g 30 -tag:v hvc1 -c:a aac -brand isom
make_video isom-hev1-aac.mp4 -c:v libx265 -preset fast -x265-params 'pools=2:frame-threads=1:log-level=error' -g 30 -tag:v hev1 -c:a aac -brand isom
make_video isom-mpeg4-aac.mp4 -c:v mpeg4 -g 30 -q:v 4 -c:a aac -brand isom
make_video flv-flv1-mp3.flv -c:v flv -g 30 -c:a libmp3lame -ar 44100
make_video flv-h264-aac.flv -c:v libx264 -preset fast -g 30 -c:a aac
make_video avi-mpeg4-mp3.avi -c:v mpeg4 -g 30 -q:v 4 -c:a libmp3lame
make_video avi-mjpeg-pcm.avi -c:v mjpeg -pix_fmt yuvj420p -q:v 4 -c:a pcm_s16le
make_video avi-h264-pcm.avi -c:v libx264 -preset fast -g 30 -c:a pcm_s16le

# Optional public WMV3/VC-1 sources. Trim with packet copy to keep the original video/audio codecs.
for codec in wmv3 vc1; do
    source="$root/downloads/$codec.wmv"
    [[ -f "$source" ]] || continue
    [[ "$("$ffprobe" -v error -select_streams v:0 -show_entries stream=codec_name \
        -of default=nw=1:nk=1 "$source")" == "$codec" ]]
    if [[ -n "$("$ffprobe" -v error -select_streams a:0 -show_entries stream=codec_name \
        -of default=nw=1:nk=1 "$source")" ]]; then
        "$ffmpeg" -nostdin -hide_banner -loglevel error -y -i "$source" -t 10 \
            -map 0:v:0 -map 0:a:0 -c copy "$generated/public-$codec.wmv"
    else
        "$ffmpeg" -nostdin -hide_banner -loglevel error -y -i "$source" -f lavfi -i "$audio" -t 10 \
            -map 0:v:0 -map 1:a:0 -c:v copy -c:a wmav2 "$generated/public-$codec.wmv"
    fi
done

shopt -s nullglob
files=("$root/fixtures/originals/"* "$generated/"*)
for input in "${files[@]}"; do
    "$ffprobe" -v error -show_entries \
        'format=filename,format_name,duration:format_tags=major_brand:stream=codec_type,codec_name,codec_tag_string,profile,width,height,r_frame_rate,avg_frame_rate,sample_rate,channels' \
        -of json "$input" > "$root/results/${input##*/}.ffprobe.json"
done
/usr/bin/shasum -a 256 "${files[@]}" > "$root/results/sha256.txt"
