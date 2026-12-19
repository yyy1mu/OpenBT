import sys
import xml.etree.ElementTree as ET


def check(path):
    root = ET.parse(path).getroot()
    if root.tag != 'EDKSYSTEM':
        raise ValueError('expected a Vivado EDKSYSTEM handoff')
    modules = {m.get('INSTANCE'): m for m in root.findall('MODULES/MODULE')}
    external = root.find('EXTERNALPORTS')
    adi, radio, control, bridge, ch32 = 'axi_ad9361', 'br_connection_0', 'BR_RADIO_AXI_0', 'br_r1t1_io', 'CH32H417_IP_0'
    issues = []
    for name in ('util_ad9361_divclk','util_ad9361_divclk_sel','util_ad9361_divclk_sel_concat','util_ad9361_divclk_reset',
                 'axi_hp1_interconnect','axi_hp2_interconnect','axi_ad9361_adc_dma','axi_ad9361_dac_dma',
                 'util_ad9361_adc_fifo','axi_ad9361_dac_fifo','util_ad9361_adc_pack','util_ad9361_dac_upack'):
        if name in modules:
            issues.append(f'unexpected IQ component {name}')

    def signal(name):
        if '/' in name:
            cell, pin = name.split('/')
            port = modules[cell].find(f"PORTS/PORT[@NAME='{pin}']") if cell in modules else None
        else:
            port = external.find(f"PORT[@NAME='{name}']")
        return port.get('SIGNAME') if port is not None else None

    def connected(*names):
        refs = [signal(name) for name in names]
        if not refs[0] or refs[0] == '__NOC__' or len(set(refs)) != 1:
            issues.append('wiring ' + ', '.join(f'{x}={y}' for x, y in zip(names, refs)))

    for name in ('OC_HOP_ENGINE_AXI_0', 'br_axi_split'):
        if name in modules:
            issues.append(f'legacy HOP component appears: {name}')
    for pin, port in [('SPI0_SS_O', 'spi0_csn_0_o'), ('SPI0_SCLK_O', 'spi0_clk_o'),
                      ('SPI0_MOSI_O', 'spi0_sdo_o'), ('SPI0_MISO_I', 'spi0_sdi_i')]:
        connected(f'sys_ps7/{pin}', port)
    connected('AD9361_CTRL_IN', 'slot_join/pad')
    connected('GND_1/dout','sys_concat_intc/In12','sys_concat_intc/In13','axi_ad9361/adc_dovf','axi_ad9361/dac_dunf')
    connected('br_legacy_zero/dout',*(f'{ch32}/dac_data_{p}' for p in ('i0','i1','q0','q1')))
    for side in ('rx', 'tx'):
        connected(f'AD9361_{side.upper()}_LOCK', f'{radio}/{side}_lock_pin', f'{control}/{side}_lock_pin')
    connected(f'{control}/br_radio_enable', f'{bridge}/br_owned', *(f'{radio}/{pin}' for pin in
              ('rf_owned', 'window_profiles_ready', 'retune_allowed')))

    for cell in (radio, control):
        for interface in modules[cell].findall('BUSINTERFACES/BUSINTERFACE'):
            if interface.get('VLNV') == 'analog.com:interface:fifo_rd:1.0' and any(
                    node.get('PHYSICAL', '').startswith(('tx_resume', 'rx_stop_auth', 'resume_capable', 'rx_resume_offer', 'rx_sealed','rx_verdict','rx_mic','tx_sealed','dm1','tx_dm1','acl_','page_scan_activity','page_cod','local_cod','inquiry_seed','scan_mode','inquiry_scan_activity')) for node in interface.iter('PORTMAP')):
                issues.append(f'unexpected ACL FIFO inference on {cell}')
                break
    acl_nets = set()
    a='BOARD_CTRL_AXI_0'
    def buswire(src,width,*dst):
        connected(src,*dst)
        net=signal(src)
        if net in acl_nets: issues.append('aliased '+src)
        acl_nets.add(net)
        for path in (src,)+dst:
            cell,name=path.split('/')
            pin=modules[cell].find(f"PORTS/PORT[@NAME='{name}']")
            peers=set(dst) if path==src else {src}
            if pin is None or pin.get('DIR')!=('O' if path==src else 'I') or int(pin.get('LEFT','0'))-int(pin.get('RIGHT','0'))+1!=width or {x.get('INSTANCE')+'/'+x.get('PORT') for x in pin.findall('CONNECTIONS/CONNECTION')}!=peers:
                issues.append('invalid secure endpoint '+path)
    for r,b,w in [('air_diag','air_diag',16),('rx_sealed_data','air_rx_data',257),('rx_sealed_ticket','air_rx_ticket',32),('rx_sealed_offer','air_rx_offer',1),('rx_sealed_seqn','air_rx_seq',1),('air_seq','air_seq',2)]:buswire(radio+'/'+r,w,a+'/'+b)
    for r,b,w in [('rx_sealed_epoch','air_epoch',32),('rx_verdict_ticket','air_ticket',32),('rx_verdict_valid','air_verdict',1),('rx_mic_ok','air_pass',1),('rx_sealed_ready','air_rx_take',1),('air_meta','air_meta',5),('air_tx_data','air_tx_data',256)]:buswire(a+'/'+b,w,radio+'/'+r)
    for n in ('air_stop','air_idle','air_tx_ready','air_attempt','air_ack'):buswire(radio+'/'+n,1,a+'/'+n)
    for n in ('air_tx_dh','air_tx_valid','air_fault'):buswire(a+'/'+n,1,radio+'/'+n)
    buswire(radio+'/rx_sealed_commit',1,control+'/rx_sealed_commit',a+'/air_accept')
    buswire(a+'/air_live',1,radio+'/air_live','radio_control/live',bridge+'/link_encrypted')
    buswire('radio_control/secure',1,a+'/air_enable',radio+'/air_enable')
    connected(adi+'/l_clk',a+'/radio_clk',radio+'/radio_clk')
    connected(radio+'/lt_addr',a+'/air_lt');connected(radio+'/poll_slot_tag',a+'/air_slot')
    buswire(a+'/air_stop_auth',2,radio+'/rx_stop_auth')
    buswire(a+'/air_resume_ticket',32,radio+'/air_resume_ticket')
    buswire(radio+'/rx_resume_offer',1,a+'/air_resume_offer')
    buswire(radio+'/resume_capable',1,control+'/resume_capable')
    for w,names in [(1,['rx_sealed_offer','rx_sealed_seqn','rx_sealed_capable','rx_resume_offer']),(32,['rx_sealed_ticket']),(176,['rx_sealed_data'])]:
        zero='air_zero_'+str(w)
        if int(modules[zero].find("PARAMETERS/PARAMETER[@NAME='CONST_VAL']").get('VALUE'),0)!=0:issues.append('nonzero '+zero)
        connected(zero+'/dout',*[(radio if w==2 else control)+'/'+n for n in names])
    for name, width in (('dm1_live', 1), ('dm1_valid', 1), ('dm1_seqn', 1), ('dm1_data', 144), ('dm1_take', 1),
                        ('tx_sealed_meta', 5), ('rx_sealed_epoch', 32), ('rx_verdict_ticket', 32), ('rx_sealed_ready', 1), ('rx_verdict_valid', 1), ('rx_mic_ok', 1), ('tx_dm1_rejected', 1), ('tx_sealed_abort', 1), ('tx_sealed_capable', 1), ('rx_sealed_capable', 1), ('rx_sealed_offer', 1), ('rx_sealed_seqn', 1), ('rx_sealed_retire', 1), ('rx_sealed_commit', 1), ('rx_sealed_abort', 1), ('rx_sealed_failed', 1), ('rx_sealed_ticket', 32), ('rx_sealed_data', 176),
                        ('tx_resume', 1), ('rx_stop_auth', 2), ('resume_capable', 1), ('rx_resume_offer', 1),
                        ('acl_rx_ext', 81), ('acl_tx_ext', 81), ('tx_dm1_data', 144), ('tx_dm1_valid', 1), ('tx_dm1_ready', 1), ('tx_dm1_acked', 1), ('page_scan_activity', 32),
                        ('page_cod', 24), ('local_cod', 24), ('inquiry_seed', 16), ('scan_mode', 2), ('inquiry_scan_activity', 32)):
        if name in ('rx_sealed_epoch','rx_verdict_ticket','rx_sealed_ready','rx_verdict_valid','rx_mic_ok','rx_sealed_capable','rx_sealed_offer','rx_sealed_seqn','rx_sealed_commit','rx_sealed_ticket','rx_sealed_data','rx_stop_auth','resume_capable','rx_resume_offer'):continue
        src, dst = (control, radio) if name in ('tx_resume', 'rx_stop_auth', 'tx_sealed_meta', 'rx_sealed_epoch', 'rx_verdict_ticket', 'rx_sealed_ready', 'rx_verdict_valid', 'rx_mic_ok', 'dm1_take', 'tx_dm1_valid', 'tx_dm1_data', 'acl_tx_ext', 'page_scan_activity',
                                                'local_cod', 'inquiry_seed', 'scan_mode', 'inquiry_scan_activity') else (radio, control)
        connected(f'{src}/{name}', f'{dst}/{name}')
        net = signal(f'{src}/{name}')
        if net in acl_nets:
            issues.append(f'shared radio signal {name}')
        acl_nets.add(net)
        for cell, direction, peer in ((src, 'O', dst), (dst, 'I', src)):
            pin = modules[cell].find(f"PORTS/PORT[@NAME='{name}']")
            bounds = (str(width-1), '0') if width > 1 else (None, None)
            if pin is None or pin.get('DIR') != direction or (pin.get('LEFT'), pin.get('RIGHT')) != bounds:
                issues.append(f'expected {width}-bit {cell}/{name} {direction}')
            elif [(link.get('INSTANCE'), link.get('PORT')) for link in pin.findall('CONNECTIONS/CONNECTION')] != [(peer, name)]:
                issues.append(f'incorrect radio endpoint {cell}/{name}')
    connected('br_zero_1/dout', f'{radio}/tx_dm1_seqn')
    connected(f'{radio}/track_stats', f'{control}/track_stats')
    for cell, direction in ((radio, 'O'), (control, 'I')):
        pin = modules[cell].find("PORTS/PORT[@NAME='track_stats']")
        if pin is None or (pin.get('DIR'), pin.get('LEFT'), pin.get('RIGHT')) != (direction, '255', '0'):
            issues.append(f'expected 256-bit {cell}/track_stats {direction}')
    connected(f'{radio}/arq_stats', f'{control}/arq_stats')
    for cell, direction in ((radio, 'O'), (control, 'I')):
        pin = modules[cell].find("PORTS/PORT[@NAME='arq_stats']")
        if pin is None or (pin.get('DIR'), pin.get('LEFT'), pin.get('RIGHT')) != (direction, '95', '0'):
            issues.append(f'expected 96-bit {cell}/arq_stats {direction}')
    connected(f'{radio}/id1_diag', f'{control}/id1_diag')
    for cell, direction in ((radio, 'O'), (control, 'I')):
        pin = modules[cell].find("PORTS/PORT[@NAME='id1_diag']")
        if pin is None or (pin.get('DIR'), pin.get('LEFT'), pin.get('RIGHT')) != (direction, '31', '0'):
            issues.append(f'expected 32-bit {cell}/id1_diag {direction}')
    connected(f'{radio}/slot_diag', f'{control}/slot_diag')
    for cell, direction in ((radio, 'O'), (control, 'I')):
        pin = modules[cell].find("PORTS/PORT[@NAME='slot_diag']")
        if pin is None or (pin.get('DIR'), pin.get('LEFT'), pin.get('RIGHT')) != (direction, '31', '0'):
            issues.append(f'expected 32-bit {cell}/slot_diag {direction}')
    connected(f'{radio}/poll_diag', f'{control}/poll_diag')
    for cell, direction in ((radio, 'O'), (control, 'I')):
        pin = modules[cell].find("PORTS/PORT[@NAME='poll_diag']")
        if pin is None or (pin.get('DIR'), pin.get('LEFT'), pin.get('RIGHT')) != (direction, '15', '0'):
            issues.append(f'expected 16-bit {cell}/poll_diag {direction}')
    for name, left, right in [('history_active', None, None), ('history_diag', '31', '0'), ('sequence_state', '4', '0')]:
        connected(f'{radio}/{name}', f'{control}/{name}')
        for cell, direction in ((radio, 'O'), (control, 'I')):
            pin = modules[cell].find(f"PORTS/PORT[@NAME='{name}']")
            if pin is None or (pin.get('DIR'), pin.get('LEFT'), pin.get('RIGHT')) != (direction, left, right):
                issues.append(f'bad snapshot pin {cell}/{name} {direction}')
    connected(f'{radio}/null_diag', f'{control}/null_diag')
    for cell, direction in ((radio, 'O'), (control, 'I')):
        pin = modules[cell].find("PORTS/PORT[@NAME='null_diag']")
        if pin is None or (pin.get('DIR'), pin.get('LEFT'), pin.get('RIGHT')) != (direction, '7', '0'):
            issues.append(f'expected 8-bit {cell}/null_diag {direction}')
    connected(f'{bridge}/align_diag', f'{control}/align_diag')
    for cell, direction in ((bridge, 'O'), (control, 'I')):
        pin = modules[cell].find("PORTS/PORT[@NAME='align_diag']")
        if pin is None or (pin.get('DIR'), pin.get('LEFT'), pin.get('RIGHT')) != (direction, '7', '0'):
            issues.append(f'expected 8-bit {cell}/align_diag {direction}')
    connected(f'{ch32}/iq_transport_idle', f'{control}/iq_transport_idle')
    connected(f'{ch32}/hop_tx_blank', 'br_zero_1/dout')
    connected(f'{adi}/l_clk', f'{adi}/clk', f'{bridge}/radio_clk', f'{radio}/radio_clk', f'{control}/radio_clk',
              f'{ch32}/adc_clk', f'{ch32}/dac_clk', 'br_radio_reset/slowest_sync_clk')
    connected('br_radio_reset/peripheral_aresetn', f'{radio}/radio_rstn', f'{control}/radio_rstn', 'mode_cdc/radio_rstn','tx_monitor/radio_rstn')
    connected('sys_rstgen/peripheral_aresetn', 'br_radio_reset/ext_reset_in',
              f'{control}/s_axi_aresetn', f'{radio}/axi_rstn', f'{bridge}/axi_rstn')
    connected('sys_ps7/FCLK_CLK0', f'{control}/s_axi_aclk', f'{radio}/axi_clk', f'{ch32}/s00_axi_aclk')
    for a, b in ((f'{bridge}/board_rstn', f'{bridge}/axi_rstn'), (f'{bridge}/raw_strobe', f'{radio}/sample_valid')):
        if signal(a) == signal(b):
            issues.append(f'separate nets shorted: {a} == {b}')
    connected(f'{adi}/br_sample_strobe', f'{bridge}/raw_strobe')
    for name in ('adc_r1_mode', 'dac_r1_mode'):
        connected(f'{adi}/{name}', f'{bridge}/{name}')
    connected(f'{ch32}/time_now_out', f'{bridge}/raw_tick')
    connected(f'{ch32}/time_valid_out', f'{bridge}/time_valid')
    connected(f'{ch32}/time_discontinuous_out', f'{bridge}/raw_jump')
    connected(f'{radio}/tx1_mute', f'{bridge}/br_mute')
    connected('radio_control/run',f'{radio}/enable')
    connected('radio_control/grant',f'{control}/br_radio_enable')
    connected('mode_cdc/mode_rstn',f'{bridge}/board_rstn')
    connected('mode_cdc/axi_clk','tx_monitor/axi_clk',f'{control}/s_axi_aclk')
    connected('mode_cdc/axi_rstn','tx_monitor/axi_rstn',f'{control}/s_axi_aresetn')
    connected('mode_cdc/radio_clk','tx_monitor/radio_clk',f'{adi}/l_clk')
    connected('radio_control/cancel','mode_cdc/cancel',f'{bridge}/cancel')
    buswire('radio_control/session',1,bridge+'/session_valid')
    for n in ('control_only','packet_encrypted'):buswire(radio+'/'+n,1,bridge+'/'+n)
    for p in ('request','target','ready','done','error'): connected('mode_cdc/'+p,bridge+'/'+p)
    for p in ('write','value','writable','completed','failed'): connected('mode_cdc/'+p,'BOARD_CTRL_AXI_0/mode_'+p)
    for p in ('mode','rx_enable'): connected('radio_control/'+p,bridge+'/'+p)
    for a,b in [('issued_id','task_id'),('issued_valid','safe')]: connected(control+'/'+a,radio+'/'+a,bridge+'/'+b)
    connected(bridge+'/epoch',bridge+'/task_epoch',radio+'/mode_epoch')
    for a,b in [('tx_packet_id','packet_id'),('tx_packet_epoch','packet_epoch'),('tx_idle','drained'),('tx_word_valid','task_valid'),('tx_word_valid','packet_ready'),('tx_rf_ready','rf_ready'),('tx_packet_live','tx_slot')]: connected(radio+'/'+a,bridge+'/'+b)
    connected(bridge+'/dac_mute',adi+'/dac_tx1_mute','tx_monitor/mute')
    connected(bridge+'/loopback_inhibit',adi+'/dac_tx1_loopback_inhibit')
    connected('tx_monitor/strobe',bridge+'/radio_sample')
    if len({signal(bridge+'/'+p) for p in ('dac_mute','loopback_inhibit','fast_dac_i','fast_dac_q','br_owned','rx_enable','task_id','packet_id','packet_epoch','epoch')})!=10: issues.append('unexpected TX alias')
    for name, width, value in [('diag_inhibit',1,1), ('br_legacy_zero',16,0)]:
        if modules[name].get('MODTYPE') != 'xlconstant': issues.append('wrong constant type '+name)
        for key, expected in [('CONST_WIDTH',width),('CONST_VAL',value)]:
            node=modules[name].find(f"PARAMETERS/PARAMETER[@NAME='{key}']")
            if node is None or int(node.get('VALUE'),0)!=expected: issues.append('unsafe '+name+' '+key)
    connected('diag_locks/In0','AD9361_RX_LOCK')
    connected('diag_locks/In1','AD9361_TX_LOCK')
    connected('diag_locks/dout','BOARD_CTRL_AXI_0/lock_pins')
    connected('BOARD_CTRL_AXI_0/tx_sense','tx_monitor/active')
    if signal('BOARD_CTRL_AXI_0/tx_sense')==signal('slot_join/radio_enable'): issues.append('shorted domains')
    for port in ["diag_permit","s_axi_aclk","s_axi_aresetn"]: connected("BOARD_CTRL_AXI_0/"+port,control+"/"+port)
    if signal('AD9361_RX_LOCK')==signal('AD9361_TX_LOCK'): issues.append('shorted lock inputs')
    connected('slot_join/window_ctrl',f'{radio}/ctrl_in')
    connected('slot_join/diag_ctrl','BOARD_CTRL_AXI_0/diag_ctrl')
    connected('slot_join/radio_enable',f'{control}/br_radio_enable')
    if len({signal('slot_join/'+n) for n in ('window_ctrl','diag_ctrl','radio_enable','pad')})!=4: issues.append('shorted ownership')
    for pin in [f'{bridge}/legacy_i',f'{bridge}/legacy_q']:
        if signal(pin) not in (None,'__NOC__'): issues.append('unexpected drive '+pin)
    connected(f'{bridge}/radio_sample', *(f'{radio}/{pin}' for pin in ('sample_valid', 'adc_valid_i', 'adc_valid_q', 'dac_valid_i', 'dac_valid_q')))
    for a, b in (('radio_tick', 'sample_tick'), ('radio_src_ok', 'tick_source_ok'), ('radio_gap', 'sample_gap'),
                 ('radio_jump', 'time_discontinuous'), ('radio_dac_arm', 'dac_enable_i'), ('radio_dac_arm', 'dac_enable_q')):
        connected(f'{bridge}/{a}', f'{radio}/{b}')
    for ch in 'iq':
        connected(f'{adi}/adc_data_{ch}0', f'{bridge}/raw_{ch}', f'{ch32}/adc_data_{ch}0')
        connected(f'{adi}/adc_valid_{ch}0', f'{bridge}/raw_{ch}_valid', f'{ch32}/adc_valid_{ch}0')
        connected(f'{adi}/dac_enable_{ch}0', f'{bridge}/dac_enable_{ch}', f'{ch32}/dac_enable_{ch}0')
        connected(f'{adi}/dac_valid_{ch}0', f'{ch32}/dac_valid_{ch}0', f'{bridge}/dac_valid_{ch}')
        if signal(f'{ch32}/dac_data_{ch}0_out') not in (None,'__NOC__'): issues.append('legacy TX connected')
        connected(f'{radio}/legacy_{ch}', 'br_legacy_zero/dout')
        connected(f'{bridge}/radio_adc_{ch}', f'{radio}/adc_{ch}')
        connected(f'{radio}/dac_{ch}', f'{bridge}/br_tx_{ch}')
        connected(f'{bridge}/fast_dac_{ch}', f'{adi}/dac_data_{ch}0')
        connected('br_legacy_zero/dout', f'{adi}/dac_data_{ch}1')
    for pin in ('page_verified', 'page_fields', 'packet_tick', 'poll_verified', 'poll_slot_tag', 'poll_channel',
                'sync_updated', 'sync_expired', 'sync_recovered', 'rx_afh_verified'):
        connected(f'{radio}/{pin}', f'{control}/{pin}')

    def bus(cell, interface):
        found = modules[cell].find(f"BUSINTERFACES/BUSINTERFACE[@NAME='{interface}']")
        return found.get('BUSNAME') if found is not None else None

    axi_bus = bus(control, 's_axi')
    if not axi_bus or axi_bus == '__NOC__' or axi_bus != bus('axi_cpu_interconnect', 'M00_AXI'):
        issues.append('BR AXI bus disconnected')
    ranges = modules['sys_ps7'].findall('MEMORYMAP//MEMRANGE')
    mapping = [(int(r.get('BASEVALUE'), 0), int(r.get('HIGHVALUE'), 0)) for r in ranges if r.get('INSTANCE') == control]
    if mapping != [(0x43c50000, 0x43c5ffff)] or any(r.get('INSTANCE') == 'OC_HOP_ENGINE_AXI_0' for r in ranges):
        issues.append(f'incorrect BR/HOP hardware address map: {mapping}')
    for cell, params in ((adi, {'BR_SPLIT_RX_LOOPBACK': 1}),
                         (control, {'WINDOW_RADIO': 1, 'ALIGN_DIAG': 1, 'NULL_DIAG_BUILD': 0x26121208, 'ARQ_DIAG': 1, 'ID1_DIAG': 1, 'SLOT_DIAG': 1, 'POLL_DIAG': 1, 'HISTORY_DIAG': 1, 'SEQN_DIAG': 1, 'SEALED_DM1_TX': 1, 'SEALED_DM1_RX': 1, 'STOP_VERDICT': 1, 'RESUME_RX': 1, 'RESUME_TX': 1, 'C_S_AXI_ADDR_WIDTH': 12}),
                         (radio, {'MIXED_ACL': 1, 'SEALED_DM1_TX': 1, 'SEALED_DM1_RX': 1, 'STOP_VERDICT': 1, 'RESUME_RX': 1, 'RESUME_TX': 1, 'DM1_QUEUE': 1, 'DM1_TX': 1, 'DM1_TX_ARQ': 1, 'DM1_RX_ARQ': 1, 'EXTERNAL_AFH_CONTROL': 0, 'PREPARE_NULL_JOB': 1, 'RX_BANK': 1, 'MAX_UNOBSERVED_PAIRS': 64, 'RECOVERY_PAIRS': 4, 'RADIO_CADENCE': 2, 'TX_PIPE_SAMPLES': 3, 'WINDOW_RADIO': 1, 'AUTO_PAGE_SCAN': 1, 'CONFIGURABLE_SCAN': 1, 'DUAL_SCAN': 1, 'LOCAL_NAP': 0x0282,
                                  'HALF_SLOT_SAMPLES': 9600, 'GUARD_SAMPLES': 615, 'TX_TAIL_SAMPLES': 64}),
                         ('br_legacy_zero', {'CONST_WIDTH': 16, 'CONST_VAL': 0})):
        for name, value in params.items():
            p = modules[cell].find(f"PARAMETERS/PARAMETER[@NAME='{name}']") if cell in modules else None
            if p is None or int(p.get('VALUE'), 0) != value:
                issues.append(f'expected {cell}/{name}={value}')
    if issues:
        raise ValueError('\n'.join(issues))


if __name__ == '__main__':
    if len(sys.argv) != 2:
        sys.exit('usage: check_br_r1t1_handoff.py SYSTEM.HWH')
    try:
        check(sys.argv[1])
    except (KeyError, ValueError, ET.ParseError, OSError) as error:
        sys.exit('BR 1R1T handoff failed\n' + str(error))
    print('BR_R1T1_HANDOFF_PASS radio_clk=rx_clk v2_gated_lanes=2 zero_lanes=2 tx_compensation=3 axi=0x43c50000+64K')
