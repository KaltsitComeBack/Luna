#ifndef LUNA_VLC_BRIDGE_H
#define LUNA_VLC_BRIDGE_H

#include <stdbool.h>
#include <stdint.h>

typedef struct LunaVLC LunaVLC;
typedef struct LunaVLCPlayer LunaVLCPlayer;

typedef struct {
    int64_t time_ms, duration_ms;
    bool ready, playing, ended, failed, seekable;
    int64_t audio_buffers, video_frames;
} LunaVLCState;

typedef struct {
    int type; // 0 audio, 1 video
    const char *description;
    unsigned width, height, channels, sample_rate;
    double frame_rate;
} LunaVLCTrack;

typedef void (*LunaVLCTrackCallback)(void *context, const LunaVLCTrack *track);

LunaVLC *luna_vlc_open(const char *library_directory);
LunaVLCPlayer *luna_vlc_play(LunaVLC *engine, const char *path, void *view, float speed, int volume, bool muted);
void luna_vlc_stop(LunaVLCPlayer *player);
LunaVLCState luna_vlc_state(LunaVLCPlayer *player);
void luna_vlc_pause(LunaVLCPlayer *player, bool paused);
void luna_vlc_seek(LunaVLCPlayer *player, int64_t time_ms);
void luna_vlc_speed(LunaVLCPlayer *player, float speed);
void luna_vlc_volume(LunaVLCPlayer *player, int volume, bool muted);
int64_t luna_vlc_inspect(LunaVLC *engine, const char *path, LunaVLCTrackCallback callback, void *context);
bool luna_vlc_poster(LunaVLC *engine, const char *path, unsigned width, unsigned height, uint8_t *pixels);

#endif
