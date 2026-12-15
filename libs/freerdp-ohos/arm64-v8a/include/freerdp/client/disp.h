/**
 * FreeRDP: A Remote Desktop Protocol Implementation
 * Display Update Virtual Channel Extension
 *
 * Copyright 2013 Marc-Andre Moreau <marcandre.moreau@gmail.com>
 * Copyright 2015 Thincast Technologies GmbH
 * Copyright 2015 DI (FH) Martin Haimberger <martin.haimberger@thincast.com>
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *     http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

#ifndef FREERDP_CHANNEL_DISP_CLIENT_DISP_H
#define FREERDP_CHANNEL_DISP_CLIENT_DISP_H

#include <freerdp/channels/disp.h>

#ifdef __cplusplus
extern "C"
{
#endif

	typedef struct s_disp_client_context DispClientContext;

	typedef UINT (*pcDispCaps)(DispClientContext* context, UINT32 MaxNumMonitors,
	                           UINT32 MaxMonitorAreaFactorA, UINT32 MaxMonitorAreaFactorB);
	typedef UINT (*pcDispSendMonitorLayout)(DispClientContext* context, UINT32 NumMonitors,
	                                        DISPLAY_CONTROL_MONITOR_LAYOUT* Monitors);

	struct s_disp_client_context
	{
		void* handle;
		void* custom;

		WINPR_ATTR_NODISCARD pcDispCaps DisplayControlCaps;
		WINPR_ATTR_NODISCARD pcDispSendMonitorLayout SendMonitorLayout;
	};

	/* A zero generation means no open display channel. Each DVC open gets a
	 * different generation for the lifetime of this client context. */
	WINPR_ATTR_NODISCARD
	FREERDP_API UINT64 freerdp_disp_get_channel_generation(DispClientContext* context);

	/* Optional synchronous admission, called at most once with the matching
	 * DVC pinned immediately before Write. It must not wait on DVC activity.
	 * A stale generation or rejected admission returns CHANNEL_RC_NOT_OPEN. */
	typedef BOOL (*pcDispSendAdmission)(void* custom);
	WINPR_ATTR_NODISCARD
	FREERDP_API UINT freerdp_disp_send_monitor_layout_for_generation(
	    DispClientContext* context, UINT64 generation, UINT32 monitorCount,
	    const DISPLAY_CONTROL_MONITOR_LAYOUT* monitors, pcDispSendAdmission admit, void* custom);

#ifdef __cplusplus
}
#endif

#endif /* FREERDP_CHANNEL_DISP_CLIENT_DISP_H */
