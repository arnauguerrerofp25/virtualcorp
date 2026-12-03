# Activitat 5 — Servei DNS (Terraform, Ansible i BIND9)

**Delegació:** 09 · **Rang:** `10.9.0.0/16` · **Nom de la delegació:** `arnauguerrerofp25` · **Node de control:** portàtil de l'alumne (Debian 13)

DNS central de la delegació 09. **Terraform** crea el contenidor LXC `dns01` i genera l'inventari Ansible dels serveis. **Kea** (`dhcp01`) li reserva la `10.9.0.137`. **Ansible** hi instal·la i configura BIND9: autoritatiu per a les zones locals i reenviador cap a `8.8.8.8` per a la resta. L'enunciat fa servir `10.1.x.x`; aquí totes les adreces són `10.9.x.x`.

| Eina | Versió |
|---|---|
| Terraform | 1.17.2 · `bpg/proxmox` 0.112.0 · `hashicorp/local` 2.9.1 |
| BIND9 | 9.20.30 (paquets de Debian 13) |
| Kea | 2.6.3 |

## 1. Desplegament

```bash
make deploy_dns
```

`deploy_dns` depèn de `deploy_dhcp`: routers, Terraform (`dhcp01`, `dns01` i inventari), Kea, relays i adreça reservada de `dns01`. Després executa `configure_dns.yml` (BIND9). Requisits: túnel WireGuard actiu, `pve01` engegat i el token de Proxmox a `terraform.local.tfvars` (fitxer local).

Només el DNS, sense tocar la resta: `cd automation/ansible && ansible-playbook playbooks/configure_dns.yml`.

## 2. Contenidor `dns01`

Mateix projecte, proveïdor, variables i estat que `dhcp01` (`infrastructure/terraform/proxmox/`).

| Paràmetre | Valor |
|---|---|
| ID · hostname | 202 · `dns01` |
| Plantilla | Debian 13, sense privilegis, només `nesting` |
| Recursos | 1 core · 512 MB · 6 GB · arrencada automàtica |
| Xarxa | `eth0` a `vmbr0` (`privada`) · **IPv4 per DHCP**, sense adreça ni passarel·la estàtiques |
| MAC | `02:00:00:00:00:89`, fixa |
| Accés | `root` amb les claus `vcorp_sysadmin.pub` i `vcorp_auditor.pub` |

**MAC:** `0x89 = 8·16 + 9 = 137`, l'últim octet de la IP. El primer octet, `02`, indica una adreça unicast administrada localment, que cap fabricant no assigna. No coincideix amb cap MAC de les VM de VirtualBox ni del pla d'adreçament.

**Pla aplicat:** `2 to add, 0 to change, 0 to destroy` (`dns01` i l'inventari); `dhcp01` sense canvis.

## 3. Inventari generat

`inventory.tf` construeix l'estructura amb `locals`, la serialitza amb `yamlencode` i la desa amb `local_file` a `automation/ansible/inventories/proxmox_lxc.yml`. El fitxer és local: Git l'ignora i no s'edita a mà.

- La MAC, el hostname, l'ID i l'adreça surten dels recursos.
- `vcorp_ipv4_cidr` i `ansible_host` només hi són si l'adreça és estàtica (`dhcp01`). `dns01` no en té.
- Grups: `terraform_services`, `kea_dhcp` i `bind_dns`, fills de `proxmox_lxc`.
- `vcorp_vm_id` s'afegeix per poder reiniciar el contenidor correcte (apartat 5).

`ansible.cfg` carrega tot el directori `inventories`. La IP dels serveis amb DHCP és a `group_vars/all/services.yml`:

```yaml
terraform_service_ip_assignments:
  - { hostname: dns01, ip_address: 10.9.0.137 }
```

La IP d'administració de `dns01` es resol des d'aquesta llista. La clau SSH dels contenidors i de `pve01` s'accepta el primer cop (`accept-new`) i, si després canvia, la connexió falla. Si es recrea un contenidor, cal `ssh-keygen -R <IP>`.

## 4. Canvis al rol `kea_dhcp`

- Les reserves de `dhcp01` i `dns01` surten del grup `terraform_services`. Les de VirtualBox continuen a `configs/address-plan.tsv`.
- Cada servei ha de tenir MAC, xarxa coneguda i **una única** adreça, la mateixa que consta al pla. Si no, el rol s'atura abans de tocar Kea.
- 16 reserves: les 13 de l'activitat 4, `dhcp01`, `dns01` i `dir-pc01`. Totes a la seva subxarxa i fora del pool.
- El domini anunciat passa de `virtualcorp.lan` a `arnauguerrerofp25.lan`, la zona que serveix BIND.

`dhcp01` manté l'adreça estàtica i `8.8.8.8` com a DNS: ha d'arrencar abans que `dns01` i no en pot dependre.

## 5. Adreça reservada de `dns01`

Terraform ha de crear `dns01` abans que Kea en conegui la MAC. El rol `lxc_dhcp_lease` comprova si respon a la `.137`; si no, executa `pct reboot` només d'aquest contenidor i espera que respongui. BIND es configura després.

## 6. Zones

Les adreces no es repeteixen: cada registre indica el nom de l'equip i la IP surt de `configs/address-plan.tsv`, la mateixa font que les reserves. Les zones són a `group_vars/bind_dns/bind.yml`.

| Zona | Registres |
|---|---|
| `arnauguerrerofp25.com` | `websrv` (DMZ) |
| `arnauguerrerofp25.lan` | `dns01`, `dhcp01`, `pve01`, `dbsrv`, `infosrv`, `websrv`, `printer0`–`printer3` i delegació de les subzones |
| `planta00.arnauguerrerofp25.lan` | `printer`, `expo1`–`expo4`, `conserge1`, `conserge2` |
| `planta01` i `planta02.arnauguerrerofp25.lan` | `printer` |
| `planta03.arnauguerrerofp25.lan` | `printer`, `dir-pc01` |
| `10.in-addr.arpa` | Buida (apartat 7) |

- **Direcció** forma part de la planta 3. `dir-pc01` tenia adreça dinàmica; per publicar-ne el nom se li reserva la `10.9.3.130` (fora del pool) i es diu `dir-pc01.planta03.arnauguerrerofp25.lan`. El PDF del disseny i la memòria de l'activitat 2 reflecteixen l'adreçament d'aquell moment.
- Els PC del pool no tenen registre: la seva adreça pot canviar.
- **TTL 3600 s**, igual que el lease DHCP. **SOA:** refresh 3600, retry 900, expire 604800 i TTL negatiu 300 s, perquè un nom nou no quedi amagat gaire temps.
- **Serial** `AAAAMMDDnn`, versionat. Cal incrementar-lo quan canvia una zona.

## 7. Configuració i seguretat de BIND9

| Decisió | Motiu |
|---|---|
| Autoritatiu i recursiu al mateix servidor | Xarxa petita, un sol DNS intern que no s'exposa a Internet. La separació es faria si s'hagués de publicar la zona `.com` |
| ACL `vcorp_clients` a `allow-query`, `allow-recursion` i `allow-query-cache` | Només les LAN de la delegació i la VPN. Els enllaços entre routers no hi són |
| `forwarders { 8.8.8.8; }` i `forward only` | Tot el que és extern passa pel reenviador; no es consulten els servidors arrel |
| `dnssec-validation auto` | Valida les respostes externes signades |
| Zona `10.in-addr.arpa` buida | Amb `forward only`, BIND no crea les seves zones buides i les consultes inverses de les IP internes sortien cap a `8.8.8.8` |
| `allow-transfer`, `allow-update` i `notify` desactivats | No hi ha servidors secundaris ni actualitzacions dinàmiques |
| `listen-on` a `127.0.0.1` i `10.9.0.137`, sense IPv6 | Només les adreces necessàries, UDP i TCP 53 |
| `version none` | No publica la versió |
| Fitxers `root:bind` `0640`, directori `0750` | BIND llegeix les zones però no les pot modificar |

**Tallafoc:** `mikrotik0` no reenvia el port 53 des de l'exterior (el NAT de VirtualBox només publica SSH i WireGuard, i només a `127.0.0.1`). No s'hi afegeixen regles: la restricció per xarxa la fa BIND. **Logs:** `journalctl -u named`, que inclou els rebutjos (`denied`).

## 8. Rol `bind_dns`

1. Comprova que cada registre té una única adreça al pla.
2. Instal·la BIND9. El DNS que rep `dns01` és ell mateix: mentre BIND no funciona, fa servir `8.8.8.8` i després restaura el `resolv.conf`.
3. Genera les zones (`named-checkzone`) i les opcions (`named-checkconf`). Un fitxer invàlid no substitueix mai el que hi ha en servei.
4. Si hi ha canvis, els handlers validen tota la configuració (`named-checkconf -z`) i recarreguen sense reiniciar.
5. Habilita i inicia `named`.

**Canviar un registre:** editar `address-plan.tsv` o `bind.yml`, incrementar el serial i executar `make deploy_dns` (actualitza Kea i BIND alhora).

## 9. Proves

| Prova | Resultat |
|---|---|
| Lease de `dns01` | `10.9.0.137` per a la MAC fixa; la conserva en renovar |
| Zones | SOA, NS i A correctes, resposta autoritativa (`aa`); inexistents i inverses, `NXDOMAIN` |
| 7 clients, un per segment | DNS `10.9.0.137`; resolen `dbsrv`, la impressora de la planta, `websrv` i `example.com` |
| Dominis externs | Memòria cau buida: 8 de 8 en menys de 300 ms, UDP i TCP. `dns01` només connecta amb `8.8.8.8:53` |
| Xarxa no autoritzada | Consultes des de `10.9.0.226` i `10.9.0.234` rebutjades i registrades |
| Transferència de zona | Denegada |
| Reinici de `dns01` i de `dhcp01` | Els serveis tornen a funcionar sols |
| Zona invàlida (prova) | El rol falla i BIND continua servint l'anterior |
| Segona execució | Terraform «No changes» i Ansible `changed=0` |

`websrv` i `dbsrv` no tenen impressora al seu segment; s'hi va provar la de la planta 0. Evidències: `docs/evidencies/act5-*.txt`.

## 10. Incidències

- **Kea no escoltava després de reiniciar `pve01`** (error de l'activitat 4): s'iniciava abans que `eth0` fos activa i no ho reintentava, tot i que `systemctl` el donava per actiu. Es va corregir amb `service-sockets-max-retries` i es va comprovar reiniciant `dhcp01`: falla a l'inici, reintenta i acaba escoltant.
- **Consultes inverses cap a Internet:** vegeu la zona `10.in-addr.arpa` de l'apartat 7. La línia `empty-zones-enable yes` no ho evitava i es va treure.
- **Resolució externa intermitent:** la primera Wi-Fi perdia paquets (fins al 75 % dels pings grans a la seva pròpia passarel·la), també des del portàtil i sense passar pel laboratori. No es va desactivar DNSSEC per dissimular-ho: es va canviar de xarxa i es van repetir les proves externes.
- **Hostname dels clons:** dins de les VM continua sent el del template (pendent des de l'activitat 4). El DNS no en depèn.
