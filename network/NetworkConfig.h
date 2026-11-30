// =============================================================================
// NetworkConfig.h
//
// Restringe el tráfico DDS a una sola interfaz de red.
//
// Por defecto Fast DDS anuncia y usa todas las interfaces del equipo (Wi-Fi,
// docker0, etc.). En el laboratorio eso puede hacer que parte del tráfico
// salga por una interfaz distinta del cable directo PC <-> Raspberry Pi, o que
// cada mensaje se envíe a varias direcciones. Si la variable de entorno
// DDS_INTERFACE_IP está definida (por ejemplo 10.0.0.2), el participante usa
// únicamente el transporte UDPv4 sobre esa dirección.
// =============================================================================
#ifndef NETWORK_CONFIG_H
#define NETWORK_CONFIG_H

#include <fastdds/dds/domain/qos/DomainParticipantQos.hpp>

namespace network {

/**
 * Si DDS_INTERFACE_IP está definida, sustituye los transportes por defecto
 * por un único transporte UDPv4 limitado a esa dirección IP.
 * @return true si se aplicó la restricción; false si la variable no existe.
 */
bool configure_interface(eprosima::fastdds::dds::DomainParticipantQos& pqos);

} // namespace network

#endif // NETWORK_CONFIG_H
