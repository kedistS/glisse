// This policy only restricts the calling process. No helper, installation,
// firewall configuration or external profile is involved.
#include "GLNetworkPolicy.h"
#include <sandbox.h>
#include <stdio.h>
#include <stdlib.h>
#include <sysexits.h>

void GLRequireLocalExecution(void) {
    // App Sandbox restricts Accessibility. Use macOS's older, process-local
    // Seatbelt interface to restrict networking while preserving local APIs.
    // This API is deprecated. Fail closed if macOS stops accepting the policy.
    static const char policy[] =
        "(version 1)\n"
        "(allow default)\n"
        "(deny network*)\n";
    char *error = NULL;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    if (sandbox_init(policy, 0, &error) != 0) {
        fprintf(stderr, "Glissé Local could not block network access. Stopping. %s\n",
                error ? error : "The macOS policy service is unavailable.");
        if (error) sandbox_free_error(error);
        exit(EX_CONFIG);
    }
#pragma clang diagnostic pop
}
