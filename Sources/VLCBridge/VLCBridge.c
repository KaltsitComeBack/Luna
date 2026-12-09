#include "VLCBridge.h"
#include <dlfcn.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// LibVLC 3 public ABI. Load the user's VLC installation on demand.
enum {
    VLCPlaying = 3,
    VLCEnded = 6,
    VLCError = 7,
    VLCParsed = 4,
};

typedef struct VLCInstance VLCInstance;
typedef struct VLCMedia VLCMedia;
typedef struct VLCPlayer VLCPlayer;
typedef struct {
    uint32_t codec, original_codec;
    int id, type, profile, level;
    union {
        struct { unsigned channels, rate; } *audio;
        struct { unsigned height, width, sar_num, sar_den, fps_num, fps_den; } *video;
        void *other;
    };
} VLCTrack;

typedef struct {
    int read_bytes;
    float input_bitrate;
    int demux_read_bytes;
    float demux_bitrate;
    int demux_corrupted, demux_discontinuity;
    int decoded_video, decoded_audio, displayed_pictures, lost_pictures;
    int played_abuffers, lost_abuffers, sent_packets, sent_bytes;
    float send_bitrate;
} VLCStats;

typedef void *(*LockCallback)(void *, void **);
typedef void (*UnlockCallback)(void *, void *, void *const *);
typedef void (*DisplayCallback)(void *, void *);

#define VLC_FUNCTIONS(X) \
    X(get_version, const char *, (void)) \
    X(new, VLCInstance *, (int, const char *const *)) \
    X(media_new_path, VLCMedia *, (VLCInstance *, const char *)) \
    X(media_release, void, (VLCMedia *)) \
    X(media_parse_with_options, int, (VLCMedia *, int, int)) \
    X(media_parse_stop, void, (VLCMedia *)) \
    X(media_get_parsed_status, int, (VLCMedia *)) \
    X(media_get_duration, int64_t, (VLCMedia *)) \
    X(media_tracks_get, unsigned, (VLCMedia *, VLCTrack ***)) \
    X(media_tracks_release, void, (VLCTrack **, unsigned)) \
    X(media_get_codec_description, const char *, (int, uint32_t)) \
    X(media_get_stats, int, (VLCMedia *, VLCStats *)) \
    X(media_player_new_from_media, VLCPlayer *, (VLCMedia *)) \
    X(media_player_release, void, (VLCPlayer *)) \
    X(media_player_set_nsobject, void, (VLCPlayer *, void *)) \
    X(media_player_play, int, (VLCPlayer *)) \
    X(media_player_stop, void, (VLCPlayer *)) \
    X(media_player_get_state, int, (VLCPlayer *)) \
    X(media_player_get_time, int64_t, (VLCPlayer *)) \
    X(media_player_set_time, void, (VLCPlayer *, int64_t)) \
    X(media_player_get_length, int64_t, (VLCPlayer *)) \
    X(media_player_is_seekable, int, (VLCPlayer *)) \
    X(media_player_set_pause, void, (VLCPlayer *, int)) \
    X(media_player_set_rate, int, (VLCPlayer *, float)) \
    X(audio_set_volume, int, (VLCPlayer *, int)) \
    X(audio_set_mute, void, (VLCPlayer *, int)) \
    X(video_set_callbacks, void, (VLCPlayer *, LockCallback, UnlockCallback, DisplayCallback, void *)) \
    X(video_set_format, void, (VLCPlayer *, const char *, unsigned, unsigned, unsigned)) \
    X(media_add_option, void, (VLCMedia *, const char *))

struct LunaVLC {
    VLCInstance *instance;
#define DECLARE(name, result, args) result (*name) args;
    VLC_FUNCTIONS(DECLARE)
#undef DECLARE
};

struct LunaVLCPlayer {
    LunaVLC *engine;
    VLCMedia *media;
    VLCPlayer *player;
};

LunaVLC *luna_vlc_open(const char *library_directory) {
    char path[4096];
    int length = snprintf(path, sizeof(path), "%s/libvlccore.dylib", library_directory);
    if (length < 0 || (size_t)length >= sizeof(path)) return NULL;
    void *core = dlopen(path, RTLD_NOW | RTLD_GLOBAL);
    if (!core) { fprintf(stderr, "Luna: %s\n", dlerror()); return NULL; }
    snprintf(path, sizeof(path), "%s/libvlc.dylib", library_directory);
    void *library = dlopen(path, RTLD_NOW | RTLD_LOCAL | RTLD_FIRST);
    LunaVLC *engine = calloc(1, sizeof(*engine));
    if (!library) { fprintf(stderr, "Luna: %s\n", dlerror()); goto failure; }
    if (!engine) goto failure;
#define LOAD(name, result, args) \
    engine->name = (result (*) args)dlsym(library, "libvlc_" #name); \
    if (!engine->name) { fprintf(stderr, "Luna: %s\n", dlerror()); goto failure; }
    VLC_FUNCTIONS(LOAD)
#undef LOAD
    if (strncmp(engine->get_version(), "3.", 2) != 0) goto failure;
    const char *options[] = {
        "--ignore-config", "--no-media-library", "--no-video-title-show", "--no-osd",
        "--no-spu", "--no-sub-autodetect-file", "--no-metadata-network-access", "--no-plugins-cache"
    };
    // LibVLC 3 finds bundled plug-ins relative to the host executable by default.
    // Point its one-time module scan at the VLC installation instead.
    length = snprintf(path, sizeof(path), "%s/../plugins", library_directory);
    if (length < 0 || (size_t)length >= sizeof(path)) goto failure;
    const char *previous_path = getenv("VLC_PLUGIN_PATH");
    char *saved_path = previous_path ? strdup(previous_path) : NULL;
    if (previous_path && !saved_path) goto failure;
    if (setenv("VLC_PLUGIN_PATH", path, 1) != 0) {
        free(saved_path);
        goto failure;
    }
    engine->instance = engine->new(sizeof(options) / sizeof(*options), options);
    if (saved_path) setenv("VLC_PLUGIN_PATH", saved_path, 1);
    else unsetenv("VLC_PLUGIN_PATH");
    free(saved_path);
    if (engine->instance) return engine;
    fprintf(stderr, "Luna: libVLC initialization failed\n");
failure:
    free(engine);
    if (library) dlclose(library);
    dlclose(core);
    return NULL;
}

LunaVLCPlayer *luna_vlc_play(LunaVLC *engine, const char *path, void *view, float speed, int volume, bool muted) {
    VLCMedia *media = engine->media_new_path(engine->instance, path);
    if (!media) return NULL;
    VLCPlayer *player = engine->media_player_new_from_media(media);
    if (!player) {
        engine->media_release(media);
        return NULL;
    }
    LunaVLCPlayer *session = malloc(sizeof(*session));
    if (!session) {
        engine->media_player_release(player);
        engine->media_release(media);
        return NULL;
    }
    *session = (LunaVLCPlayer){engine, media, player};
    engine->media_player_set_nsobject(player, view);
    luna_vlc_speed(session, speed);
    luna_vlc_volume(session, volume, muted);
    if (engine->media_player_play(player) == 0) return session;
    luna_vlc_stop(session);
    return NULL;
}

void luna_vlc_stop(LunaVLCPlayer *session) {
    LunaVLC *engine = session->engine;
    engine->media_player_stop(session->player);
    engine->media_player_set_nsobject(session->player, NULL);
    engine->media_player_release(session->player);
    engine->media_release(session->media);
    free(session);
}

LunaVLCState luna_vlc_state(LunaVLCPlayer *session) {
    LunaVLC *engine = session->engine;
    VLCPlayer *player = session->player;
    int state = engine->media_player_get_state(player);
    VLCStats stats = {0};
    engine->media_get_stats(session->media, &stats);
    return (LunaVLCState){
        .time_ms = engine->media_player_get_time(player),
        .duration_ms = engine->media_player_get_length(player),
        .ready = stats.displayed_pictures > 0,
        .playing = state == VLCPlaying,
        .ended = state == VLCEnded,
        .failed = state == VLCError,
        .seekable = engine->media_player_is_seekable(player) != 0,
        .audio_buffers = stats.played_abuffers,
        .video_frames = stats.displayed_pictures,
    };
}

void luna_vlc_pause(LunaVLCPlayer *session, bool paused) {
    session->engine->media_player_set_pause(session->player, paused);
}
void luna_vlc_seek(LunaVLCPlayer *session, int64_t time_ms) {
    session->engine->media_player_set_time(session->player, time_ms);
}
void luna_vlc_speed(LunaVLCPlayer *session, float speed) {
    session->engine->media_player_set_rate(session->player, speed);
}
void luna_vlc_volume(LunaVLCPlayer *session, int volume, bool muted) {
    session->engine->audio_set_volume(session->player, volume);
    session->engine->audio_set_mute(session->player, muted);
}

int64_t luna_vlc_inspect(LunaVLC *engine, const char *path, LunaVLCTrackCallback callback, void *context) {
    VLCMedia *media = engine->media_new_path(engine->instance, path);
    if (!media) return -1;
    if (engine->media_parse_with_options(media, 0, 1500) != 0) {
        engine->media_release(media);
        return -1;
    }
    int status = 0;
    for (int attempts = 0; attempts < 100 && !status; attempts++) {
        usleep(20000);
        status = engine->media_get_parsed_status(media);
    }
    if (status != VLCParsed) {
        engine->media_parse_stop(media);
        engine->media_release(media);
        return -1;
    }
    VLCTrack **tracks = NULL;
    unsigned count = engine->media_tracks_get(media, &tracks);
    for (unsigned i = 0; i < count; i++) {
        VLCTrack *track = tracks[i];
        LunaVLCTrack info = {
            .type = track->type,
            .description = engine->media_get_codec_description(track->type, track->codec)
        };
        if (track->type == 0 && track->audio) {
            info.channels = track->audio->channels;
            info.sample_rate = track->audio->rate;
        } else if (track->type == 1 && track->video) {
            info.width = track->video->width;
            info.height = track->video->height;
            if (track->video->fps_den) info.frame_rate = (double)track->video->fps_num / track->video->fps_den;
        } else {
            continue;
        }
        callback(context, &info);
    }
    if (tracks) engine->media_tracks_release(tracks, count);
    int64_t duration = engine->media_get_duration(media);
    engine->media_release(media);
    return duration;
}

typedef struct {
    pthread_mutex_t lock;
    uint8_t *scratch, *target;
    size_t size;
    bool ready;
} Poster;

static void *lock_poster(void *opaque, void **planes) {
    Poster *poster = opaque;
    pthread_mutex_lock(&poster->lock);
    *planes = poster->scratch;
    return NULL;
}
static void unlock_poster(void *opaque, void *picture, void *const *planes) {
    (void)picture;
    (void)planes;
    Poster *poster = opaque;
    if (!poster->ready) {
        memcpy(poster->target, poster->scratch, poster->size);
        poster->ready = true;
    }
    pthread_mutex_unlock(&poster->lock);
}

bool luna_vlc_poster(LunaVLC *engine, const char *path, unsigned width, unsigned height, uint8_t *pixels) {
    if (!width || !height || width > 512 || height > 512) return false;
    VLCMedia *media = engine->media_new_path(engine->instance, path);
    if (!media) return false;
    engine->media_add_option(media, ":no-audio");
    engine->media_add_option(media, ":avcodec-hw=none");
    VLCPlayer *player = engine->media_player_new_from_media(media);
    engine->media_release(media);
    if (!player) return false;
    unsigned pitch = width * 4;
    Poster poster = {.lock = PTHREAD_MUTEX_INITIALIZER, .target = pixels, .size = pitch * height};
    if (posix_memalign((void **)&poster.scratch, 64, poster.size) == 0) {
        engine->video_set_callbacks(player, lock_poster, unlock_poster, NULL, &poster);
        engine->video_set_format(player, "RV32", width, height, pitch);
        if (engine->media_player_play(player) == 0) {
            for (int attempts = 0; attempts < 100; attempts++) {
                usleep(20000);
                pthread_mutex_lock(&poster.lock);
                bool ready = poster.ready;
                pthread_mutex_unlock(&poster.lock);
                if (ready || engine->media_player_get_state(player) >= VLCEnded) break;
            }
        }
        engine->media_player_stop(player);
        free(poster.scratch);
    }
    engine->media_player_release(player);
    pthread_mutex_destroy(&poster.lock);
    return poster.ready;
}
