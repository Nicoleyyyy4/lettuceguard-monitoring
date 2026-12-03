#pragma once

// Only the dedicated network task may call these connection/probe functions.
void startNetworkConnectivity();
bool pollNetworkConnectivity();
bool verifiedClockReady();
void reportControllerReset();
