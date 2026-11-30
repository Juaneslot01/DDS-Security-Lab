// =============================================================================
// NetworkConfig.cxx — ver NetworkConfig.h
// =============================================================================
#include "NetworkConfig.h"

#include <fastdds/rtps/transport/UDPv4TransportDescriptor.h>

#include <cstdlib>
#include <iostream>
#include <memory>
#include <string>

namespace network {

bool configure_interface(eprosima::fastdds::dds::DomainParticipantQos& pqos)
{
    const char* ip = std::getenv("DDS_INTERFACE_IP");
    if (ip == nullptr || std::string(ip).empty())
    {
        std::cerr << "ℹ️ [Network] DDS_INTERFACE_IP no definida: se usan todas las interfaces.\n";
        return false;
    }

    auto udp = std::make_shared<eprosima::fastdds::rtps::UDPv4TransportDescriptor>();
    udp->interfaceWhiteList.emplace_back(ip);

    pqos.transport().use_builtin_transports = false;
    pqos.transport().user_transports.push_back(udp);

    std::cerr << "🌐 [Network] Tráfico DDS restringido a la interfaz " << ip << "\n";
    return true;
}

} // namespace network
