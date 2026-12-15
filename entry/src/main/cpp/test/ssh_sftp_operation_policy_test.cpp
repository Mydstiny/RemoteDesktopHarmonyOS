#include "test_runner.h"
#include "ssh/ssh_sftp_operation_policy.h"

#include <deque>
#include <functional>
#include <string>
#include <vector>

RDP_TEST_CASE(ssh_sftp_operation_classifies_before_queued_recovery) {
    std::vector<std::string> trace;
    std::deque<std::function<void()>> ownerCommands;
    SshSftpOperationObservation observed;

    ownerCommands.emplace_back([&]() {
        observed = ObserveSshSftpOperationOnOwner(
            [&]() {
                trace.emplace_back("operation");
                return -41;
            },
            [&](int errorCode) {
                trace.emplace_back("classification");
                return errorCode == -41;
            });
    });
    ownerCommands.emplace_back([&]() {
        trace.emplace_back("recovery");
    });

    while (!ownerCommands.empty()) {
        std::function<void()> command = std::move(ownerCommands.front());
        ownerCommands.pop_front();
        command();
    }

    RDP_ASSERT_EQ(observed.errorCode, -41);
    RDP_ASSERT(observed.transportLost);
    RDP_ASSERT_EQ(trace.size(), static_cast<size_t>(3));
    RDP_ASSERT(trace[0] == "operation");
    RDP_ASSERT(trace[1] == "classification");
    RDP_ASSERT(trace[2] == "recovery");
}

RDP_TEST_CASE(ssh_sftp_writer_keeps_its_owner_until_its_primitive_completes) {
    SshSftpWriteRetryGate<int> gate;
    int first = 1, second = 2;
    gate.observe(first, true, false);
    RDP_ASSERT(gate.blocks() && gate.blocks(&second) && !gate.blocks(&first));
    gate.observe(second, true, false);
    gate.observe(second, false, false);
    RDP_ASSERT(gate.owner() == &first);
    gate.observe(first, true, true);
    RDP_ASSERT(gate.blocks(&second) && !gate.blocks(&first));
    gate.observe(first, false, true);
    RDP_ASSERT(!gate.blocks());
    gate.observe(second, true, true);
    RDP_ASSERT(!gate.blocks());
    gate.observe(second, true, false);
    RDP_ASSERT(gate.owner() == &second);
    gate.observe(second, false, false);
    RDP_ASSERT(!gate.blocks());
    gate.observe(first, true, false);
    gate.reset();
    RDP_ASSERT(!gate.blocks());
}
