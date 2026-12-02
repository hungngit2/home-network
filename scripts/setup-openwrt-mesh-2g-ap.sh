#!/bin/sh
# Provision a 2.4 GHz-only, swconfig OpenWrt router (e.g. Xiaomi MiWiFi Nano R1CL)
# as a dumb AP whose only uplink is an 802.11s mesh to redmi-rm2100-f0.
#
# Required env: MESH_KEY, PASS_IOT
# Optional env: AP_HOSTNAME MESH_ID MESH_IFNAME CHANNEL_2G COUNTRY SSID_IOT MOBILITY_DOMAIN
#
# Run: (export ...; cat scripts/setup-openwrt-mesh-2g-ap.sh) | ssh root@192.168.1.1 'sh -s'
# The peer must have a mesh point with the same MESH_ID/MESH_KEY on the same channel.

set -eu

AP_HOSTNAME="${AP_HOSTNAME:-xiaomi-r1cl-iot-1}"
MESH_ID="${MESH_ID:-lotus-mesh}"
MESH_IFNAME="${MESH_IFNAME:-iot-mesh}"
CHANNEL_2G="${CHANNEL_2G:-1}"
COUNTRY="${COUNTRY:-US}"
SSID_IOT="${SSID_IOT:-home IoT}"
MOBILITY_DOMAIN="${MOBILITY_DOMAIN:-1076}"

for v in MESH_KEY PASS_IOT; do
    eval "[ -n \"\${$v:-}\" ]" || { echo "Error: $v is required" >&2; exit 1; }
done

cp /etc/config/network /etc/config/network.bak-mesh2g 2>/dev/null || true
cp /etc/config/wireless /etc/config/wireless.bak-mesh2g 2>/dev/null || true

uci set system.@system[0].hostname="${AP_HOSTNAME}"
uci set system.@system[0].zonename='Asia/Ho_Chi_Minh'
uci set system.@system[0].timezone='<+07>-7'
uci commit system

# Dumb-AP firewall
if [ -f /etc/config/firewall ]; then
    while uci -q delete firewall.@rule[0]; do :; done
    while uci -q delete firewall.@forwarding[0]; do :; done
    while uci -q delete firewall.@zone[0]; do :; done
    uci set firewall.@defaults[0].input='ACCEPT'
    uci set firewall.@defaults[0].output='ACCEPT'
    uci set firewall.@defaults[0].forward='REJECT'
    uci commit firewall
fi

# Network: eth0.1 is a cable-only rescue interface, kept out of br-lan so a
# cable plus the mesh can never form a loop.
while uci -q delete network.@switch_vlan[0]; do :; done
while uci -q delete network.@switch[0]; do :; done
while uci -q delete network.@device[0]; do :; done
for s in lan wan wan6 iot rescue; do uci -q delete network.$s || true; done

SW=$(uci add network switch)
uci set network.${SW}.name='switch0'
uci set network.${SW}.reset='1'
uci set network.${SW}.enable_vlan='1'
V1=$(uci add network switch_vlan)
uci set network.${V1}.device='switch0'
uci set network.${V1}.vlan='1'
uci set network.${V1}.ports='0 2 4 6t'

uci set network.rescue=interface
uci set network.rescue.device='eth0.1'
uci set network.rescue.proto='static'
uci set network.rescue.ipaddr='192.168.1.1/24'

uci set network.br_lan_dev=device
uci set network.br_lan_dev.name='br-lan'
uci set network.br_lan_dev.type='bridge'
uci set network.br_lan_dev.stp='1'
uci set network.br_lan_dev.igmp_snooping='1'
uci set network.br_lan_dev.vlan_filtering='1'
uci set network.br_lan_dev.bridge_empty='1'
uci add_list network.br_lan_dev.ports="${MESH_IFNAME}"

for vid in 1 10; do
    b=$(uci add network bridge-vlan)
    uci set network.${b}.device='br-lan'
    uci set network.${b}.vlan="${vid}"
    uci add_list network.${b}.ports="${MESH_IFNAME}:t"
done

uci set network.lan=interface
uci set network.lan.device='br-lan.1'
uci set network.lan.proto='dhcp'
uci set network.lan.hostname="${AP_HOSTNAME}"
uci set network.lan.peerdns='0'
uci set network.iot=interface
uci set network.iot.device='br-lan.10'
uci set network.iot.proto='none'
uci commit network

if [ -f /etc/config/dhcp ]; then
    uci -q set dhcp.lan.ignore='1' || true
    uci -q set dhcp.lan.ra='disabled' || true
    uci -q set dhcp.lan.dhcpv6='disabled' || true
    uci -q set dhcp.odhcpd.maindhcp='0' || true
    uci commit dhcp
    /etc/init.d/dnsmasq disable 2>/dev/null || true
    /etc/init.d/odhcpd disable 2>/dev/null || true
fi

# Wireless
for s in $(uci show wireless | grep '=wifi-iface' | cut -d. -f2 | cut -d= -f1); do
    uci -q delete wireless.$s || true
done
uci set wireless.radio0.disabled='0'
uci set wireless.radio0.country="${COUNTRY}"
uci set wireless.radio0.channel="${CHANNEL_2G}"
uci set wireless.radio0.htmode='HT20'
uci set wireless.radio0.cell_density='0'

add_ap() {
    sec="$1"; ssid="$2"; pass="$3"; net="$4"; ft="$5"; isolate="$6"
    uci set wireless.${sec}=wifi-iface
    uci set wireless.${sec}.device='radio0'
    uci set wireless.${sec}.mode='ap'
    uci set wireless.${sec}.ssid="${ssid}"
    uci set wireless.${sec}.network="${net}"
    uci set wireless.${sec}.encryption='psk2+ccmp'
    uci set wireless.${sec}.key="${pass}"
    uci set wireless.${sec}.ieee80211k='1'
    uci set wireless.${sec}.ieee80211v='1'
    uci set wireless.${sec}.bss_transition='1'
    uci set wireless.${sec}.time_advertisement='2'
    uci set wireless.${sec}.multicast_to_unicast_all='1'
    uci set wireless.${sec}.mcast_rate='24000'
    uci set wireless.${sec}.basic_rate='12000 24000'
    uci set wireless.${sec}.cell_density='high'
    uci set wireless.${sec}.ocv='0'
    if [ "${ft}" = "1" ]; then
        uci set wireless.${sec}.ieee80211r='1'
        uci set wireless.${sec}.ieee80211w='1'
        uci set wireless.${sec}.mobility_domain="${MOBILITY_DOMAIN}"
        uci set wireless.${sec}.ft_over_ds='0'
        uci set wireless.${sec}.ft_psk_generate_local='1'
        uci set wireless.${sec}.wpa_disable_eapol_key_retries='1'
    else
        uci set wireless.${sec}.ieee80211r='0'
        uci set wireless.${sec}.ieee80211w='0'
    fi
    [ "${isolate}" = "1" ] && uci set wireless.${sec}.isolate='1'
    return 0
}
add_ap ap_iot "${SSID_IOT}" "${PASS_IOT}" iot 0 0

uci set wireless.mesh2g=wifi-iface
uci set wireless.mesh2g.device='radio0'
uci set wireless.mesh2g.mode='mesh'
uci set wireless.mesh2g.encryption='sae'
uci set wireless.mesh2g.mesh_id="${MESH_ID}"
uci set wireless.mesh2g.key="${MESH_KEY}"
uci set wireless.mesh2g.mesh_fwding='1'
uci set wireless.mesh2g.mesh_rssi_threshold='0'
uci set wireless.mesh2g.ifname="${MESH_IFNAME}"
uci set wireless.mesh2g.multicast_to_unicast_all='1'
uci commit wireless

echo "Config written for ${AP_HOSTNAME}. Reboot (or restart network + wifi) to apply."
