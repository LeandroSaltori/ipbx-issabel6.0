"""Dados de EXEMPLO (ficticios) para as imagens do manual. Gera o SQL da central e do painel. Sempre os mesmos dados, para a imagem so mudar quando a tela mudar."""
import random, sys, datetime as D
R = random.Random(7); HOJE = D.datetime(2026, 12, 15, 10, 30)
RAM = [('201', 'Maria Souza'), ('202', 'João Pereira'), ('203', 'Carlos Lima'), ('204', 'Ana Costa'), ('205', 'Paulo Dias'), ('206', 'Julia Ramos'), ('207', 'Bruna Alves'), ('208', 'Renato Melo'), ('209', 'Recepção'), ('210', 'Diretoria')]
FIL = {'500': ('Suporte', ['203', '204', '206']), '501': ('Comercial', ['201', '202', '205']), '502': ('Financeiro', ['207', '208'])}
CLI = ['1198888000%d' % i for i in range(1, 10)] + ['1633330001', '1633330002', '1144440003', '2155550004', '16999990010', '16999990011']
q = lambda s: "'" + str(s).replace("'", "''") + "'"
def central():
    o = ["DROP DATABASE IF EXISTS asterisk; DROP DATABASE IF EXISTS asteriskcdrdb; CREATE DATABASE asterisk CHARACTER SET utf8; CREATE DATABASE asteriskcdrdb CHARACTER SET utf8; USE asterisk;",
    "CREATE TABLE users(extension varchar(20) PRIMARY KEY, password varchar(20), name varchar(50), voicemail varchar(50), ringtimer int, noanswer varchar(100), recording varchar(50), outboundcid varchar(50), sipname varchar(50));",
    "CREATE TABLE devices(id varchar(20) PRIMARY KEY, tech varchar(10), dial varchar(50), devicetype varchar(5), user varchar(50), description varchar(50), emergency_cid varchar(100));",
    "CREATE TABLE sip(id varchar(20), keyword varchar(30), data varchar(255), flags int); CREATE TABLE pjsip(id varchar(20), keyword varchar(30), data varchar(255), flags int);",
    "CREATE TABLE queues_config(extension varchar(20) PRIMARY KEY, descr varchar(35), grppre varchar(100), alertinfo varchar(254), ringing int, maxwait varchar(8), password varchar(20), ivr_id varchar(8), dest varchar(50), cwignore int, queuewait int, use_queue_context int, monitor_type varchar(5), monitor_heard int, monitor_spoken int);",
    "CREATE TABLE queues_details(id varchar(45), keyword varchar(30), data varchar(150), flags int);",
    "CREATE TABLE ringgroups(grpnum varchar(20) PRIMARY KEY, strategy varchar(50) NOT NULL, grptime smallint NOT NULL, grppre varchar(100) DEFAULT NULL, grplist varchar(255) NOT NULL, annmsg_id int DEFAULT NULL, postdest varchar(255) DEFAULT NULL, description varchar(35) NOT NULL, alertinfo varchar(255) DEFAULT NULL, remotealert_id int DEFAULT NULL, needsconf varchar(10) DEFAULT NULL, toolate_id int DEFAULT NULL, ringing varchar(80) DEFAULT NULL, cwignore varchar(10) DEFAULT NULL, cfignore varchar(10) DEFAULT NULL, cpickup varchar(10) DEFAULT NULL, recording varchar(10) DEFAULT 'dontcare');",
    "CREATE TABLE incoming(cidnum varchar(20), extension varchar(50), destination varchar(50), privacyman int, alertinfo varchar(255), ringing varchar(20), mohclass varchar(80), description varchar(80), grppre varchar(80));",
    "CREATE TABLE trunks(trunkid int PRIMARY KEY, name varchar(50), tech varchar(20), outcid varchar(40), keepcid varchar(4), maxchans varchar(6), failscript varchar(255), dialoutprefix varchar(255), channelid varchar(255), usercontext varchar(255), provider varchar(40), disabled varchar(4));",
    "CREATE TABLE timeconditions(timeconditions_id int PRIMARY KEY, displayname varchar(50), time int, truegoto varchar(50), falsegoto varchar(50), deptname varchar(50), generate_hint int);",
    "CREATE TABLE timegroups_groups(id int PRIMARY KEY AUTO_INCREMENT, description varchar(50)); CREATE TABLE timegroups_details(id int PRIMARY KEY AUTO_INCREMENT, timegroupid int, time varchar(100));",
    "CREATE TABLE ivr_details(id int PRIMARY KEY, name varchar(50), description varchar(150), announcement int, directdial varchar(50), invalid_loops varchar(10), invalid_destination varchar(50), timeout_time int, timeout_destination varchar(50)); CREATE TABLE ivr_entries(ivr_id int, selection varchar(10), selected varchar(10), dest varchar(50), ivr_ret int);",
    "CREATE TABLE announcement(announcement_id int PRIMARY KEY, description varchar(50), recording_id int, allow_skip int, post_dest varchar(255), return_ivr int, noanswer int, repeat_msg varchar(2)); CREATE TABLE recordings(id int PRIMARY KEY, displayname varchar(50), filename blob, description varchar(254), fcode int);",
    "CREATE TABLE meetme(exten varchar(50) PRIMARY KEY, options varchar(15), userpin varchar(50), adminpin varchar(50), description varchar(50), joinmsg_id int, users int, music varchar(80)); CREATE TABLE admin(variable varchar(20) PRIMARY KEY, value varchar(80)); INSERT INTO admin VALUES('need_reload','false'); CREATE TABLE miscdests(id int PRIMARY KEY, description varchar(100), destdial varchar(100)); CREATE TABLE daynight(ext varchar(10), dmode varchar(40), dest varchar(255)); CREATE TABLE findmefollow(grpnum varchar(20) PRIMARY KEY, strategy varchar(50), grptime int, grplist varchar(255));",
    "INSERT INTO meetme VALUES('8000','','','','Reunião semanal',0,0,''),('8001','','','','Treinamento',0,0,'');"]
    for e, n in RAM:
        o.append(f"INSERT INTO users(extension,password,name,ringtimer,recording,sipname) VALUES({q(e)},'',{q(n)},0,'','');INSERT INTO devices VALUES({q(e)},'pjsip','PJSIP/{e}','fixed',{q(e)},{q(n)},'');INSERT INTO sip VALUES({q(e)},'secret','exemplo-senha-ficticia',2),({q(e)},'callerid',{q(n + ' <' + e + '>')},3);" + ("INSERT INTO sip VALUES('206','webrtc','yes',4);" if e == '206' else ''))
    for f, (n, ms) in FIL.items():
        o.append(f"INSERT INTO queues_config(extension,descr,maxwait,dest,monitor_type) VALUES({q(f)},{q(n)},'120','ext-group,600,1','b');" + ''.join(f"INSERT INTO queues_details VALUES({q(f)},{q(k)},{q(v)},0);" for k, v in [('strategy', 'rrmemory'), ('timeout', '15'), ('retry', '5'), ('wrapuptime', '5'), ('maxlen', '0'), ('monitor-format', 'wav')]) + ''.join(f"INSERT INTO queues_details VALUES({q(f)},'member','Local/{m}@from-queue/n,0',{i});" for i, m in enumerate(ms)))
    o.append("INSERT INTO ringgroups(grpnum,strategy,grptime,grplist,postdest,description) VALUES('600','ringall',20,'201-202-205','ext-queues,501,1','Vendas'),('601','hunt',15,'209-210','app-blackhole,hangup,1','Recepção e Diretoria');"
      "INSERT INTO trunks VALUES(1,'Operadora-Principal','pjsip','','off','','','','Operadora-Principal','','','off'),(2,'Operadora-Reserva','pjsip','','off','','','','Operadora-Reserva','','','off'),(3,'Celular-Gateway','pjsip','','off','','','','Celular-Gateway','','','off');"
      "INSERT INTO incoming(cidnum,extension,destination,description) VALUES('','1633330000','timeconditions,1,1','Número principal'),('','1633330009','ext-queues,500,1','Suporte direto');"
      "INSERT INTO timegroups_groups VALUES(1,'Horário Comercial'),(2,'Feriados');INSERT INTO timegroups_details(timegroupid,time) VALUES(1,'08:00-18:00|mon-fri|*|*'),(1,'08:00-12:00|sat|*|*'),(2,'00:00-23:59|*|25|dec'),(2,'00:00-23:59|*|1|jan');"
      "INSERT INTO timeconditions VALUES(1,'Horário Comercial',1,'ivr-1,s,1','app-announcement-1,s,1','',0);"
      "INSERT INTO recordings VALUES(1,'Boas-vindas','custom/boas-vindas','Saudação inicial',0),(2,'Fora do horário','custom/fora-horario','Aviso de fora do horário',0);"
      "INSERT INTO announcement VALUES(1,'Fora do horário',2,0,'app-blackhole,hangup,1',0,0,'');"
      "INSERT INTO ivr_details VALUES(1,'Atendimento','Menu principal',1,'','3','ext-group,601,1',10,'ext-group,601,1');"
      "INSERT INTO ivr_entries VALUES(1,'1','1','ext-queues,501,1',0),(1,'2','2','ext-queues,500,1',0),(1,'3','3','ext-queues,502,1',0),(1,'9','9','ext-group,601,1',0);")
    cdr, ql, pq = [], [], []; n = 0
    def linha(t, s, d, ch, dch, dur, bil, disp, uid, rec='', ctx='from-internal', cn=''):
        cdr.append(f"({q(t)},{q(s)},{q(s)},{q(d)},{q(ctx)},{q(ch)},{q(dch)},'Dial','',{dur},{bil},{q(disp)},3,{q(cn)},{q(uid)},'','1633330000',{q(rec)},{q(s)},'',{q(uid)})")
    for dia in range(60, -1, -1):
        base = (HOJE - D.timedelta(days=dia)).replace(hour=8, minute=0)
        wd = base.weekday()
        if wd == 6: continue
        qt = (58 if wd < 5 else 16) if dia else 24
        fim = 10 if wd < 5 else 4
        if dia == 0: fim = 2.4
        ts = sorted(R.uniform(0, fim * 3600) for _ in range(qt))
        for s in ts:
            t = base + D.timedelta(seconds=int(s)); n += 1; uid = f"{int(t.timestamp())}.{n}"; tp = R.random(); c = R.choice(CLI); e = R.choice(RAM[:8])[0]
            T = t.strftime('%Y-%m-%d %H:%M:%S')
            if tp < .55:
                f = R.choices(list(FIL), [5, 4, 2])[0]; ag = R.choice(FIL[f][1]); esp = R.randint(4, 45); ok = R.random() < .87; fala = R.randint(35, 420)
                rec = f"q-{f}-{c}-{t.strftime('%Y%m%d-%H%M%S')}-{uid}.wav" if ok else ''
                linha(T, c, f, f'PJSIP/Operadora-Principal-{n:06x}', f'Local/{ag}@from-queue-{n:06x};1' if ok else '', esp + (fala if ok else 0), fala if ok else 0, 'ANSWERED' if ok else 'NO ANSWER', uid, rec, 'ext-queues')
                ql.append((T, uid, f, 'NONE', 'ENTERQUEUE', '', c, '1'))
                t2 = (t + D.timedelta(seconds=esp)).strftime('%Y-%m-%d %H:%M:%S')
                nm = dict(RAM)[ag]
                if ok:
                    ql.append((t2, uid, f, nm, 'CONNECT', str(esp), uid, '3')); ql.append(((t + D.timedelta(seconds=esp + fala)).strftime('%Y-%m-%d %H:%M:%S'), uid, f, nm, R.choice(['COMPLETECALLER', 'COMPLETEAGENT']), str(esp), str(fala), '1'))
                    if R.random() < .35: pq.append((t + D.timedelta(seconds=esp + fala + 20), c, R.choices([5, 4, 3, 2, 1], [55, 25, 11, 5, 4])[0], 'SIM' if R.random() < .88 else 'NAO', ag, f, uid, rec))
                else: ql.append((t2, uid, f, 'NONE', 'ABANDON', '1', '1', str(esp)))
            elif tp < .85:
                ok = R.random() < .8; fala = R.randint(25, 380)
                linha(T, e, c, f'PJSIP/{e}-{n:06x}', f'PJSIP/Operadora-Principal-{n:06x}', 14 + (fala if ok else 12), fala if ok else 0, 'ANSWERED' if ok else R.choice(['NO ANSWER', 'BUSY']), uid, f"out-{c}-{e}-{t.strftime('%Y%m%d-%H%M%S')}-{uid}.wav" if ok else '')
            else:
                d = R.choice([x for x, _ in RAM if x != e]); ok = R.random() < .8; fala = R.randint(10, 160)
                linha(T, e, d, f'PJSIP/{e}-{n:06x}', f'PJSIP/{d}-{n:06x}', 6 + (fala if ok else 14), fala if ok else 0, 'ANSWERED' if ok else 'NO ANSWER', uid)
    o.append("USE asteriskcdrdb; CREATE TABLE cdr(calldate datetime, clid varchar(80), src varchar(80), dst varchar(80), dcontext varchar(80), channel varchar(80), dstchannel varchar(80), lastapp varchar(80), lastdata varchar(80), duration int, billsec int, disposition varchar(45), amaflags int, accountcode varchar(20), uniqueid varchar(32), userfield varchar(255), did varchar(50), recordingfile varchar(255), cnum varchar(80), cnam varchar(80), linkedid varchar(32), KEY(calldate), KEY(uniqueid));")
    o.append("INSERT INTO cdr VALUES " + ',\n'.join(cdr) + ';')
    T = "CREATE TABLE queue_log(id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY, time DATETIME NOT NULL, callid VARCHAR(64), queuename VARCHAR(64), agent VARCHAR(64), event VARCHAR(32), data1 VARCHAR(255), data2 VARCHAR(255), data3 VARCHAR(255), data4 VARCHAR(255), data5 VARCHAR(255));"
    I = "INSERT INTO queue_log(time,callid,queuename,agent,event,data1,data2,data3) VALUES " + ',\n'.join('(' + ','.join(q(x) for x in l) + ')' for l in ql) + ';'
    o.append(T + I + 'USE asterisk;' + T + I + 'USE asteriskcdrdb;')
    o.append("CREATE TABLE pesquisa(id int PRIMARY KEY AUTO_INCREMENT, data date, hora time, telefone varchar(30), avaliacao varchar(5), solucao varchar(5), operador varchar(20), fila varchar(20), uniqueid varchar(40), recordingfile varchar(255)); INSERT INTO pesquisa(data,hora,telefone,avaliacao,solucao,operador,fila,uniqueid,recordingfile) VALUES " + ',\n'.join('(' + ','.join(q(x) for x in (a.strftime('%Y-%m-%d'), a.strftime('%H:%M:%S'), b, c, d, e, f, g, h)) + ')' for a, b, c, d, e, f, g, h in pq) + ';')
    return '\n'.join(o)
def painel():
    at = lambda **k: (HOJE - D.timedelta(**k)).strftime('%Y-%m-%d %H:%M:%S'); o = []
    o.append("DELETE FROM system_users;")
    P = '["mod_dashboard","mod_filas","mod_whatsapp","mod_relatorios","mod_configuracoes","listen_recordings","send_whatsapp","manage_settings","schedule_reports","click_to_call","all"]'
    for i, (nm, em, rl, ex) in enumerate([('Maria Souza', 'maria@exemplo.com.br', 'Administrador', '201'), ('João Pereira', 'joao@exemplo.com.br', 'Supervisor', '202'), ('Ana Costa', 'ana@exemplo.com.br', 'Usuário', '204')], 1):
        o.append(f"INSERT INTO system_users(id,name,email,role,extension,whatsapp,permissions,status,created_at,updated_at) VALUES({i},{q(nm)},{q(em)},{q(rl)},{q(ex)},'1199999000{i}',{q(P)},'Ativo',{q(at(days=20))},{q(at(days=2))});")
    for i, (e, n) in enumerate(RAM): o.append(f"INSERT OR REPLACE INTO extensions_config(extension,agent_name,tech,whatsapp_number,send_call_recording,send_ai_summary) VALUES({q(e)},{q(n)},{q('WebRTC' if e == '206' else 'PJSIP')},{q('1199999%04d' % (i + 1)) if i < 6 else q('')},{int(i in (1, 3))},{int(i == 2)});")
    for f, (n, _) in FIL.items(): o.append(f"INSERT OR REPLACE INTO queues_config(queue_number,queue_name,abandon_enabled,abandon_msg,supervisor_whatsapp) VALUES({q(f)},{q(n)},1,'Olá! Vimos que você tentou falar com a gente. Como podemos ajudar?','11999990002');")
    o.append("DELETE FROM crm_contacts;")
    C = [('Carlos Almeida', '5511988880001', 'carlos@exemplo.com.br', 'Loja Aurora', 'Cliente'), ('Fernanda Rocha', '5511988880002', 'fernanda@exemplo.com.br', 'Rocha & Filhos', 'Comercial'), ('Ricardo Nunes', '5511988880003', '', 'Nunes Transportes', 'Financeiro'), ('Patrícia Gomes', '5511988880004', 'patricia@exemplo.com.br', '', 'VIP'), ('Eduardo Martins', '5511988880005', '', 'Martins Eletro', 'Novo Lead')]
    C += [(f'Cliente Exemplo {i:03d}', f'5516999991{i:03d}', '', 'Empresa Modelo', 'Cliente') for i in range(1, 121)]
    for c in C: o.append("INSERT INTO crm_contacts(name,phone,email,company,tag,source) VALUES(" + ','.join(map(q, c)) + ",'Manual');")
    S = [('5511988880001', '201', 'ext-prisma-no-answer', 'Olá! Vimos que você tentou ligar para nosso setor. Como podemos ajudar?', 'success', 1), ('5511999990002', '202', 'Notificação Interna', 'Atenção, João: você teve uma chamada não atendida do número 11 98888-0003.', 'success', 3), ('5511988880002', '203', 'ext-prisma-transbordo', 'Olá! Já iniciamos seu atendimento VIP por aqui.', 'success', 5), ('5511988880004', '202', 'ext-prisma-audio', 'Gravação da sua chamada', 'success', 26), ('5511988880005', '201', 'ext-prisma-no-answer', 'Olá! Vimos que você tentou ligar...', 'failed', 30), ('5511988880003', '203', 'Notificação Interna', 'Atenção, Ana: chamada não atendida.', 'success', 50)]
    for i, (p, e, r, m, s, h) in enumerate(S): o.append(f"INSERT INTO sent_logs(phone,call_id,extension,rule_type,message,status,created_at) VALUES({q(p)},'c{i}',{q(e)},{q(r)},{q(m)},{q(s)},{q(at(hours=h))});")
    o.append(f"INSERT INTO wa_scheduled(phone,contact_name,message,send_at,source,created_by) VALUES('5511988880001','Carlos Almeida','Bom dia, Carlos! Segue o resumo de ontem.','2026-12-16 08:00:00','Chat IA','Maria Souza');")
    H = [('Maria Souza', 'user', 'Qual foi a última ligação do Carlos Almeida?', 40), ('Maria Souza', 'assistant', 'A última ligação de Carlos Almeida foi hoje, às 09:42. Quem atendeu foi Ana Costa (ramal 204) e a conversa durou 3 min 12 s.', 40), ('Maria Souza', 'user', 'Quantas chamadas a fila Suporte perdeu ontem?', 35), ('Maria Souza', 'assistant', 'Ontem a fila Suporte recebeu 22 chamadas e perdeu 3.', 35), ('João Pereira', 'user', 'agende o resumo de ontem para o Carlos às 8h', 90), ('João Pereira', 'assistant', 'Pronto: envio agendado para amanhã, às 08:00.', 90)]
    for u, r, c, m in H: o.append(f"INSERT INTO ai_chat_history(username,role,content,created_at) VALUES({q(u)},{q(r)},{q(c)},{q(at(minutes=m))});")
    W = [('in', 'Quantas ligações tivemos hoje?', 25), ('out', 'Hoje foram 24 ligações: 21 atendidas e 3 perdidas.', 25), ('in', 'E a fila Comercial?', 22), ('out', 'A fila Comercial recebeu 7 ligações hoje e atendeu 6.', 22)]
    for d, t, m in W: o.append(f"INSERT INTO wa_asst_log(at,phone,dir,text,status) VALUES({q(at(minutes=m))},'5511999990001',{q(d)},{q(t)},'ok');")
    o.append(f"INSERT INTO wa_asst_raw(at,body) VALUES({q(at(minutes=22))},'{{}}');")
    o.append("DELETE FROM wp_dss; INSERT INTO wp_dss(uid,slot,label,number) VALUES('1',0,'João Pereira','202'),('1',1,'Ana Costa','204'),('1',2,'Carlos Lima','203'),('1',3,'Financeiro','207'),('1',4,'Recepção','209');")
    for k, v in {'auth_disabled': '1', 'ami_user': 'exemplo', 'ami_secret': 'exemplo', 'api_url': 'https://api.exemplo.com.br/v2', 'api_token': 'exemplo', 'ai_api_key': 'chave_de_exemplo', 'ai_provider': 'groq', 'wa_asst_enabled': '1', 'wa_asst_allowed': '11999990001, 11999990002', 'softphone_server': 'cliente.exemplo.com.br'}.items(): o.append(f"INSERT OR REPLACE INTO settings(key_name,value_val) VALUES({q(k)},{q(v)});")
    return '\n'.join(o)
if __name__ == '__main__': sys.stdout.write({'central': central, 'painel': painel}[sys.argv[1]]())
