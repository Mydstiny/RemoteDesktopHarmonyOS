#ifndef RDP_UDP_POLL_SCHEDULE_H
#define RDP_UDP_POLL_SCHEDULE_H

#include <stdbool.h>
#include <stdint.h>

enum { RDP_EVENT_WAIT_MS = 50 };

typedef enum {
    RDP_EVENT_SERVICE_NONE,
    RDP_EVENT_SERVICE_NETWORK,
    RDP_EVENT_SERVICE_UDP_DEADLINE
} RdpEventService;

typedef struct {
    bool enabled;
    uint64_t lastServiceMs;
} RdpUdpPollSchedule;

static inline uint32_t RdpUdpPollWaitMs(const RdpUdpPollSchedule* schedule, uint64_t nowMs)
{
    if (!schedule->enabled) return RDP_EVENT_WAIT_MS;
    const uint64_t elapsed = nowMs - schedule->lastServiceMs;
    return elapsed >= RDP_EVENT_WAIT_MS ? 0 : RDP_EVENT_WAIT_MS - (uint32_t)elapsed;
}

static inline RdpEventService RdpUdpServiceAfterWait(const RdpUdpPollSchedule* schedule,
                                                    bool networkReady, uint64_t nowMs)
{
    // One full FreeRDP check already services multitransport. Only the
    // no-network case needs a separate poll for deadlines.
    if (networkReady) return RDP_EVENT_SERVICE_NETWORK;
    if (schedule->enabled && RdpUdpPollWaitMs(schedule, nowMs) == 0)
        return RDP_EVENT_SERVICE_UDP_DEADLINE;
    return RDP_EVENT_SERVICE_NONE;
}

static inline void RdpUdpServiceCompleted(RdpUdpPollSchedule* schedule, uint64_t nowMs)
{
    schedule->lastServiceMs = nowMs;
}

#endif
