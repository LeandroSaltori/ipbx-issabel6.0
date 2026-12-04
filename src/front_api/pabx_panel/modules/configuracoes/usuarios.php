<?php
if (!defined('IPBX_PANEL')) { http_response_code(404); exit; } // acesso direto pela URL e proibido: so o index.php (com login) carrega esta tela
/**
 * IPbx Prisma - Módulo de Gestão de Usuários, Perfis & Permissões Granulares v8.0
 */

$msg_success = '';
$msg_error = '';
$modal_error = '';
$modal_data = [];

// Processar formulário de adicionar/editar usuário
if ($_SERVER['REQUEST_METHOD'] === 'POST' && isset($_POST['action_save_user'])) {
    $user_data = [
        'id'          => intval($_POST['user_id'] ?? 0),
        'name'        => trim($_POST['user_name'] ?? ''),
        'email'       => trim($_POST['user_email'] ?? ''),
        'role'        => trim($_POST['user_role'] ?? 'Usuário'),
        'extension'   => trim($_POST['user_extension'] ?? ''),
        'wp_custom'   => (($_POST['user_extension'] ?? '') === '__custom__') ? 1 : 0,
        'wp_host'     => trim($_POST['user_wp_host'] ?? ''),
        'wp_port'     => intval($_POST['user_wp_port'] ?? 8089),
        'wp_user'     => trim($_POST['user_wp_user'] ?? ''),
        'wp_pass'     => (string)($_POST['user_wp_pass'] ?? ''),
        'whatsapp'    => trim($_POST['user_whatsapp'] ?? ''),
        'webphone'    => !empty($_POST['user_webphone']) ? 1 : 0,
        'password'    => (string)($_POST['user_password'] ?? ''),
        'permissions' => isset($_POST['permissions']) && is_array($_POST['permissions']) ? $_POST['permissions'] : []
    ];

    if ($user_data['wp_custom']) $user_data['extension'] = '';
    $res = saveSystemUser($user_data);
    if ($res['success']) {
        $msg_success = $res['message'];
    } else {
        // O erro aparece dentro da própria janela do cadastro, que reabre com o que foi digitado (menos a senha)
        $modal_error = $res['error'];
        $modal_data = $user_data; unset($modal_data['password'], $modal_data['wp_pass']);
    }
}

// Importar usuários do painel clássico (sem senhas; entrada pela escolha na tela de login)
if ($_SERVER['REQUEST_METHOD'] === 'POST' && isset($_POST['action_import_classic']) && hasUserPermission('manage_settings')) {
    require_once __DIR__ . '/../../includes/sso.php';
    $imp = ssoImportAll();
    if ($imp['ok']) {
        $msg_success = "Importação concluída: {$imp['novos']} usuário(s) novo(s); {$imp['existentes']} já existiam e foram mantidos.";
        logUserAction('Importou usuários do painel clássico', "novos={$imp['novos']}", 'CONFIG');
    } else { $msg_error = $imp['error']; }
}

// Processar exclusão de usuário
if ($_SERVER['REQUEST_METHOD'] === 'POST' && isset($_POST['action_delete_user'])) {
    $del_id = intval($_POST['delete_user_id'] ?? 0);
    if ($del_id > 0 && $del_id === (int)($_SESSION['logged_user_id'] ?? 0)) {
        $msg_error = "Você não pode excluir o próprio usuário enquanto estiver logado.";
    } elseif ($del_id > 0) {
        if (deleteSystemUser($del_id)) {
            $msg_success = "Usuário removido com sucesso.";
        } else {
            $msg_error = "Não foi possível remover este usuário.";
        }
    }
}

// Buscar usuários reais do SQLite
$system_users = getAllSystemUsers();

// Ramais configurados como WebRTC no PABX (só esses registram no Webphone)
$webrtc_set = function_exists('getWebrtcExtensionSet') ? getWebrtcExtensionSet() : [];

// Carregar lista real de ramais cadastrados
$available_extensions = [];
try {
    if (isset($db)) {
        $q_ext = $db->query("SELECT extension, agent_name, tech FROM extensions_config ORDER BY CAST(extension AS UNSIGNED) ASC");
        if ($q_ext) {
            while ($r = $q_ext->fetch(PDO::FETCH_ASSOC)) {
                $available_extensions[$r['extension']] = "{$r['agent_name']} ({$r['extension']} - " . strtoupper($r['tech'] ?: 'PJSIP') . ")";
            }
        }
    }
} catch (Exception $e) {}

?>

<div class="space-y-6">
    <!-- Header Módulo -->
    <div class="bg-slate-900/90 border border-slate-800 rounded-2xl p-5 shadow-xl flex flex-col md:flex-row items-center justify-between gap-4">
        <div>
            <h3 class="text-base font-extrabold text-white flex items-center gap-2.5">
                <i class="fa-solid fa-users-gear text-amber-400 text-lg"></i> Gestão de Usuários, Perfis & Permissões Granulares
            </h3>
            <span class="text-xs text-slate-400">Configuração individual de acessos por módulo, níveis de perfis pré-definidos (Admin, Supervisor, Usuário, Personalizado) e ações de áudio/WhatsApp</span>
        </div>

        <?php if (hasUserPermission('manage_settings')): ?>
        <form method="POST" onsubmit="return confirm('Importar os usuários do painel clássico? Os que já existem não serão alterados.');" style="margin:0">
            <button type="submit" name="action_import_classic" value="1" class="px-4 py-2 bg-slate-800 hover:bg-slate-700 text-slate-200 rounded-xl text-xs font-bold transition flex items-center gap-1.5" style="white-space:nowrap;flex-shrink:0;width:auto;overflow:visible"><i class="fa-solid fa-file-import"></i> Importar do painel clássico</button>
        </form>
        <?php endif; ?>
        <button onclick="openAddUserModal()" class="px-4 py-2 bg-brand-600 hover:bg-brand-500 text-white rounded-xl text-xs font-bold transition shadow-lg shadow-brand-600/20 flex items-center gap-1.5">
            <i class="fa-solid fa-user-plus"></i> Criar Novo Usuário
        </button>
    </div>

    <!-- Feedback Alerts -->
    <?php if (!empty($msg_success)): ?>
        <div class="p-4 bg-emerald-500/10 border border-emerald-500/30 text-emerald-300 rounded-2xl text-xs font-bold flex items-center gap-2">
            <i class="fa-solid fa-circle-check text-base"></i> <?php echo htmlspecialchars($msg_success); ?>
        </div>
    <?php endif; ?>
    <?php if (!empty($msg_error)): ?>
        <div class="p-4 bg-rose-500/10 border border-rose-500/30 text-rose-300 rounded-2xl text-xs font-bold flex items-center gap-2">
            <i class="fa-solid fa-triangle-exclamation text-base"></i> <?php echo htmlspecialchars($msg_error); ?>
        </div>
    <?php endif; ?>

    <!-- CARDS DOS PERFIS DE SISTEMA -->
    <div class="grid grid-cols-1 md:grid-cols-4 gap-4 text-xs">
        <div class="bg-slate-900/80 border border-purple-500/30 p-4 rounded-2xl space-y-1">
            <div class="flex items-center justify-between">
                <span class="font-extrabold text-purple-300">Administrador</span>
                <i class="fa-solid fa-shield-halved text-purple-400 text-sm"></i>
            </div>
            <p class="text-[11px] text-slate-400">Acesso Total irrestrito a todos os módulos, configurações e ações sensíveis.</p>
        </div>
        <div class="bg-slate-900/80 border border-brand-500/30 p-4 rounded-2xl space-y-1">
            <div class="flex items-center justify-between">
                <span class="font-extrabold text-brand-300">Supervisor</span>
                <i class="fa-solid fa-user-tie text-brand-400 text-sm"></i>
            </div>
            <p class="text-[11px] text-slate-400">Visualização de filas, CDR, relatórios, escuta de áudios e disparos de WhatsApp.</p>
        </div>
        <div class="bg-slate-900/80 border border-cyan-500/30 p-4 rounded-2xl space-y-1">
            <div class="flex items-center justify-between">
                <span class="font-extrabold text-cyan-300">Usuário / Atendente</span>
                <i class="fa-solid fa-headset text-cyan-400 text-sm"></i>
            </div>
            <p class="text-[11px] text-slate-400">Acesso ao Dashboard, Filas Ao Vivo e chamadas via Webphone / Click-to-Call.</p>
        </div>
        <div class="bg-slate-900/80 border border-amber-500/30 p-4 rounded-2xl space-y-1">
            <div class="flex items-center justify-between">
                <span class="font-extrabold text-amber-300">Personalizado</span>
                <i class="fa-solid fa-sliders text-amber-400 text-sm"></i>
            </div>
            <p class="text-[11px] text-slate-400">Seleção manual e sob medida de cada módulo e recurso granular.</p>
        </div>
    </div>

    <!-- TABELA DE USUÁRIOS E PERMISSÕES -->
    <div class="bg-slate-900/90 border border-slate-800 rounded-3xl p-6 shadow-2xl space-y-4">
        <div class="flex items-center justify-between border-b border-slate-800 pb-3">
            <h4 class="text-sm font-extrabold text-white flex items-center gap-2">
                <i class="fa-solid fa-users text-cyan-400"></i> Usuários Cadastrados no PABX
            </h4>
            <span class="text-xs text-slate-400 font-mono"><?php echo count($system_users); ?> Usuários Ativos</span>
        </div>

        <div class="overflow-x-auto custom-scrollbar">
            <table class="w-full text-left text-xs text-slate-300">
                <thead class="bg-slate-950 uppercase text-[9px] font-bold text-slate-400 tracking-wider">
                    <tr>
                        <th class="p-3">Usuário</th>
                        <th class="p-3">E-mail / Login</th>
                        <th class="p-3">Perfil / Nível</th>
                        <th class="p-3">Ramal PABX Vinculado</th>
                        <th class="p-3">WhatsApp (Notificações)</th>
                        <th class="p-3">Permissões Ativas</th>
                        <th class="p-3 text-right">Ações</th>
                    </tr>
                </thead>
                <tbody class="divide-y divide-slate-800/80 font-mono text-[11px]">
                    <?php foreach ($system_users as $u): ?>
                        <?php 
                            $role_badge = 'bg-brand-500/20 text-brand-300 border-brand-500/30';
                            if ($u['role'] === 'Administrador') $role_badge = 'bg-purple-500/20 text-purple-300 border-purple-500/30';
                            if ($u['role'] === 'Supervisor')    $role_badge = 'bg-brand-500/20 text-brand-300 border-brand-500/30';
                            if ($u['role'] === 'Usuário')       $role_badge = 'bg-cyan-500/20 text-cyan-300 border-cyan-500/30';
                            if ($u['role'] === 'Personalizado') $role_badge = 'bg-amber-500/20 text-amber-300 border-amber-500/30';
                        ?>
                        <tr class="hover:bg-slate-800/40 transition">
                            <td class="p-3 font-extrabold text-white flex items-center gap-2">
                                <div class="w-7 h-7 rounded-full bg-slate-800 border border-slate-700 text-amber-400 flex items-center justify-center font-bold text-xs">
                                    <?php echo strtoupper(substr($u['name'], 0, 1)); ?>
                                </div>
                                <?php echo htmlspecialchars($u['name']); ?>
                            </td>
                            <td class="p-3 text-slate-300"><?php echo htmlspecialchars($u['email']); ?></td>
                            <td class="p-3">
                                <span class="px-2 py-0.5 rounded text-[10px] font-bold border <?php echo $role_badge; ?>">
                                    <?php echo htmlspecialchars($u['role']); ?>
                                </span>
                            </td>
                            <td class="p-3 text-emerald-400 font-bold">
                                <i class="fa-solid fa-headset mr-1"></i> Ramal <?php echo htmlspecialchars($u['extension'] ?: 'Sem Ramal'); ?>
                            </td>
                            <td class="p-3 text-cyan-400 font-bold">
                                <i class="fa-brands fa-whatsapp mr-1"></i> <?php echo htmlspecialchars($u['whatsapp'] ?: 'Sem WhatsApp'); ?>
                            </td>
                            <td class="p-3">
                                <div class="flex items-center gap-1 flex-wrap">
                                    <?php if ($u['role'] === 'Administrador'): ?>
                                        <span class="px-2 py-0.5 bg-purple-500/20 text-purple-300 border border-purple-500/30 rounded text-[9px] font-sans font-bold">
                                            🌟 Acesso Total (Master)
                                        </span>
                                    <?php else: ?>
                                        <?php 
                                            $perm_labels = [
                                                'mod_dashboard' => 'Dashboard',
                                                'mod_filas' => 'Filas',
                                                'mod_whatsapp' => 'WhatsApp',
                                                'mod_relatorios' => 'Relatórios',
                                                'mod_configuracoes' => 'Configurações',
                                                'listen_recordings' => '🎧 Gravações',
                                                'send_whatsapp' => '💬 Disparos WA',
                                                'manage_settings' => '⚙️ Alterar Configs',
                                                'schedule_reports' => '📅 Agendamentos',
                                                'click_to_call' => '📞 Click-to-Call',
                                                'supervise_calls' => '👂 Supervisionar chamadas',
                                                'ai_chat' => '🤖 Chat IA'
                                            ];
                                            $plist = $u['permissions_list'] ?? [];
                                        ?>
                                        <?php foreach ($plist as $pk): ?>
                                            <span class="px-1.5 py-0.5 bg-slate-950 border border-slate-800 rounded text-[9px] text-slate-300 font-sans">
                                                <?php echo $perm_labels[$pk] ?? $pk; ?>
                                            </span>
                                        <?php endforeach; ?>
                                    <?php endif; ?>
                                </div>
                            </td>
                            <td class="p-3 text-right">
                                <div class="flex items-center justify-end gap-1.5">
                                    <button onclick='openEditUserModal(<?php $__uj = $u; $__uj['wp_pass_set'] = !empty($u['wp_pass']) ? 1 : 0; unset($__uj['wp_pass'], $__uj['password_hash']); echo json_encode($__uj); ?>)' class="px-2.5 py-1 bg-slate-800 hover:bg-slate-700 text-white rounded-lg font-bold text-[10px] transition border border-slate-700 flex items-center gap-1">
                                        <i class="fa-solid fa-pen"></i> Editar
                                    </button>
                                    <?php if ($u['id'] != 1): ?>
                                        <form method="POST" action="index.php?module=configuracoes&action=usuarios" onsubmit="return confirm('Deseja realmente remover o usuário <?php echo htmlspecialchars($u['name']); ?>?');">
                                            <input type="hidden" name="action_delete_user" value="1">
                                            <input type="hidden" name="delete_user_id" value="<?php echo $u['id']; ?>">
                                            <button type="submit" class="p-1 bg-rose-500/20 hover:bg-rose-500/40 text-rose-300 border border-rose-500/30 rounded-lg transition" title="Excluir Usuário">
                                                <i class="fa-solid fa-trash-can text-xs px-1"></i>
                                            </button>
                                        </form>
                                    <?php endif; ?>
                                </div>
                            </td>
                        </tr>
                    <?php endforeach; ?>
                </tbody>
            </table>
        </div>
    </div>
</div>

<!-- MODAL POPUP DE CRIAR / EDITAR USUÁRIO (IDÊNTICO AO LAYOUT SOLICITADO) -->
<div id="modal-user-form" class="fixed inset-0 z-50 hidden bg-slate-950/80 backdrop-blur-md flex items-center justify-center p-4">
    <div class="bg-slate-900 border border-amber-500/30 rounded-3xl max-w-2xl w-full p-6 shadow-2xl space-y-5 animate-fadeIn max-h-[90vh] overflow-y-auto custom-scrollbar">
        <div class="flex items-center justify-between border-b border-slate-800 pb-3">
            <div class="flex items-center gap-3">
                <div class="w-10 h-10 rounded-2xl bg-amber-500/20 text-amber-400 flex items-center justify-center font-bold text-lg border border-amber-500/30 shadow">
                    <i class="fa-solid fa-user-gear"></i>
                </div>
                <div>
                    <h4 id="user-modal-title" class="text-base font-extrabold text-white">Criar Novo Usuário</h4>
                    <span class="text-xs text-slate-400 font-mono">Vínculo de Ramal, WhatsApp e Permissões de Acesso</span>
                </div>
            </div>
            <button onclick="closeUserModal()" class="text-slate-400 hover:text-white transition">
                <i class="fa-solid fa-xmark text-lg"></i>
            </button>
        </div>

        <form id="form-user" method="POST" action="index.php?module=configuracoes&action=usuarios" class="space-y-4" novalidate onsubmit="return validateUserForm(event)">
            <input type="hidden" name="action_save_user" value="1">
            <input type="hidden" id="form-user-id" name="user_id" value="0">

            <div class="grid grid-cols-1 md:grid-cols-2 gap-4">
                <!-- Nome Completo -->
                <div class="space-y-1">
                    <label class="text-xs font-bold text-slate-300 block">Nome Completo:</label>
                    <input type="text" id="form-user-name" name="user_name" required placeholder="Ex: Leandro Silva" class="w-full px-3.5 py-2.5 bg-slate-950 border border-slate-800 rounded-xl text-xs text-white focus:border-brand-500 focus:outline-none font-bold">
                </div>

                <!-- E-mail / Login -->
                <div class="space-y-1">
                    <label class="text-xs font-bold text-slate-300 block">E-mail / Login:</label>
                    <input type="email" id="form-user-email" name="user_email" required placeholder="leandro@prismatelecom.com.br" class="w-full px-3.5 py-2.5 bg-slate-950 border border-slate-800 rounded-xl text-xs text-white focus:border-brand-500 focus:outline-none font-bold">
                </div>

                <!-- Nível / Perfil -->
                <div class="space-y-1">
                    <label class="text-xs font-bold text-purple-300 block flex items-center justify-between">
                        <span>Nível / Perfil:</span>
                        <span id="role-badge-tip" class="text-[10px] text-slate-400 font-mono">Pré-definido</span>
                    </label>
                    <select id="form-user-role" name="user_role" onchange="updatePermissionsByRole(this.value)" class="w-full px-3.5 py-2.5 bg-slate-950 border border-slate-800 rounded-xl text-xs text-white focus:border-purple-500 focus:outline-none font-bold cursor-pointer">
                        <option value="Administrador">Administrador (Acesso Total)</option>
                        <option value="Supervisor">Supervisor (Gestão & Relatórios)</option>
                        <option value="Usuário">Usuário (Atendente / Operacional)</option>
                        <option value="Personalizado">PERSONALIZADO (Customizado sob Medida)</option>
                    </select>
                </div>

                <!-- Vincular Ramal PABX (WebRTC/PJSIP) -->
                <div class="space-y-1">
                    <label class="text-xs font-bold text-emerald-400 block">Vincular Ramal PABX (WebRTC/PJSIP):</label>
                    <select id="form-user-extension" name="user_extension" class="w-full px-3.5 py-2.5 bg-slate-950 border border-slate-800 rounded-xl text-xs text-emerald-300 focus:border-emerald-500 focus:outline-none font-mono font-bold cursor-pointer">
                        <option value="">-- Sem Ramal Vinculado --</option>
                        <?php foreach ($available_extensions as $e_code => $e_label): ?>
                            <?php $__is_wr = isset($webrtc_set[(string)$e_code]); ?>
                            <option value="<?php echo $e_code; ?>" data-webrtc="<?php echo $__is_wr ? '1' : '0'; ?>"><?php echo $e_label . ($__is_wr ? ' · WebRTC' : ' · sem WebRTC'); ?></option>
                        <?php endforeach; ?>
                        <option value="__custom__">Personalizado (outro servidor)…</option>
                    </select>
                    <div id="wp-custom-box" class="hidden mt-2 p-3 rounded-xl bg-slate-950 border border-emerald-500/30 grid grid-cols-2 gap-2">
                        <p class="col-span-2 text-[10px] text-slate-400">Registra o Webphone deste usuário em outro servidor (ex.: testar o ramal de outro cliente). O navegador conecta direto nesse servidor por WSS, que precisa estar liberado e com certificado aceito.</p>
                        <input type="text" id="form-wp-host" name="user_wp_host" placeholder="Domínio ou IP (ex.: cliente.ddns.net)" autocomplete="off" class="col-span-2 px-3 py-2 bg-slate-900 border border-slate-800 rounded-lg text-xs text-emerald-300 font-mono focus:border-emerald-500 focus:outline-none">
                        <input type="number" id="form-wp-port" name="user_wp_port" min="1" max="65535" value="8089" placeholder="Porta WSS" autocomplete="off" class="px-3 py-2 bg-slate-900 border border-slate-800 rounded-lg text-xs text-emerald-300 font-mono focus:border-emerald-500 focus:outline-none">
                        <input type="text" id="form-wp-user" name="user_wp_user" placeholder="Usuário / ramal" autocomplete="off" class="px-3 py-2 bg-slate-900 border border-slate-800 rounded-lg text-xs text-emerald-300 font-mono focus:border-emerald-500 focus:outline-none">
                        <input type="password" id="form-wp-pass" name="user_wp_pass" placeholder="Senha" autocomplete="new-password" class="col-span-2 px-3 py-2 bg-slate-900 border border-slate-800 rounded-lg text-xs text-emerald-300 font-mono focus:border-emerald-500 focus:outline-none">
                        <span id="form-wp-pass-note" class="col-span-2 text-[10px] text-slate-400" style="display:none">Senha já salva (criptografada). Deixe em branco para mantê-la.</span>
                    </div>
                </div>
            </div>

            <!-- Webphone do usuário (usa o ramal vinculado acima) -->
            <label class="flex items-start gap-3 p-3 rounded-xl bg-slate-950 border border-slate-800 cursor-pointer">
                <input type="checkbox" id="form-user-webphone" name="user_webphone" value="1" class="mt-0.5 rounded border-slate-700 bg-slate-900 text-emerald-500 focus:ring-emerald-500">
                <span>
                    <span class="text-xs font-bold text-emerald-400 block"><i class="fa-solid fa-headset mr-1"></i> Habilitar Webphone (atender e ligar pelo navegador)</span>
                    <span class="text-[10px] text-slate-400 block">Usa o ramal vinculado acima, sem digitar senha. O ramal precisa estar configurado como WebRTC no PABX; com esta opção marcada, os ramais sem WebRTC ficam apagados na lista.</span>
                    <span id="form-user-webphone-warn" class="text-[11px] font-bold text-amber-300 block mt-1" style="display:none"></span>
                </span>
            </label>

            <!-- WhatsApp do Usuário (Notificações) -->
            <div class="space-y-1">
                <label class="text-xs font-bold text-cyan-400 block">Número do WhatsApp do Usuário (Notificações) <span class="text-slate-400 font-normal">— opcional</span>:</label>
                <input type="text" id="form-user-whatsapp" name="user_whatsapp" placeholder="5511999998888" class="w-full px-3.5 py-2.5 bg-slate-950 border border-slate-800 rounded-xl text-xs text-cyan-300 focus:border-cyan-500 focus:outline-none font-mono font-bold">
                <span class="text-[10px] text-slate-400 block">Número de WhatsApp do usuário com DDD para onde o sistema enviará relatórios em PDF, relatórios periódicos e notificações. Pode ficar em branco: o usuário só não recebe esses envios por WhatsApp.</span>
            </div>

            <!-- Senha de acesso ao painel -->
            <div class="space-y-1">
                <label class="text-xs font-bold text-amber-400 block">Senha de acesso ao painel:</label>
                <input type="password" id="form-user-password" name="user_password" minlength="8" autocomplete="new-password" placeholder="Mínimo 8 caracteres (em branco mantém a atual)" class="w-full px-3.5 py-2.5 bg-slate-950 border border-slate-800 rounded-xl text-xs text-amber-200 focus:border-amber-500 focus:outline-none font-mono">
            
                <p class="text-[10px] text-slate-400 leading-relaxed">Esta senha vale para entrar no painel, no login inicial da central: use o usuário (ou o e-mail) deste cadastro. Ao salvar, a mudança vale na hora nos dois painéis.</p>
            </div>

            <!-- SEÇÃO 1: PERMISSÕES DE ACESSO AOS MÓDULOS -->
            <div class="space-y-2 pt-3 border-t border-slate-800">
                <div class="flex items-center justify-between">
                    <label class="text-xs font-extrabold text-white flex items-center gap-2">
                        <i class="fa-solid fa-layer-group text-brand-400"></i> Permissões de Acesso aos Módulos:
                    </label>
                    <span class="text-[10px] text-slate-400 font-mono">Visualização & Navegação</span>
                </div>
                
                <div class="grid grid-cols-1 sm:grid-cols-2 gap-2 text-xs text-slate-300">
                    <label class="flex items-center gap-2.5 p-2.5 bg-slate-950 rounded-xl border border-slate-800 cursor-pointer hover:bg-slate-800/40 transition">
                        <input type="checkbox" name="permissions[]" value="mod_dashboard" class="perm-check rounded border-slate-700 bg-slate-900 text-brand-600 focus:ring-brand-500 w-4 h-4 cursor-pointer">
                        <span class="font-bold text-white">Dashboard</span>
                    </label>
                    <label class="flex items-center gap-2.5 p-2.5 bg-slate-950 rounded-xl border border-slate-800 cursor-pointer hover:bg-slate-800/40 transition">
                        <input type="checkbox" name="permissions[]" value="mod_filas" class="perm-check rounded border-slate-700 bg-slate-900 text-brand-600 focus:ring-brand-500 w-4 h-4 cursor-pointer">
                        <span class="font-bold text-white">Atendimento & Filas</span>
                    </label>
                    <label class="flex items-center gap-2.5 p-2.5 bg-slate-950 rounded-xl border border-slate-800 cursor-pointer hover:bg-slate-800/40 transition">
                        <input type="checkbox" name="permissions[]" value="mod_whatsapp" class="perm-check rounded border-slate-700 bg-slate-900 text-brand-600 focus:ring-brand-500 w-4 h-4 cursor-pointer">
                        <span class="font-bold text-white">WhatsApp & Automação</span>
                    </label>
                    <label class="flex items-center gap-2.5 p-2.5 bg-slate-950 rounded-xl border border-slate-800 cursor-pointer hover:bg-slate-800/40 transition">
                        <input type="checkbox" name="permissions[]" value="mod_relatorios" class="perm-check rounded border-slate-700 bg-slate-900 text-brand-600 focus:ring-brand-500 w-4 h-4 cursor-pointer">
                        <span class="font-bold text-white">Relatórios & Gravações</span>
                    </label>
                    <label class="flex items-center gap-2.5 p-2.5 bg-slate-950 rounded-xl border border-slate-800 cursor-pointer hover:bg-slate-800/40 transition sm:col-span-2">
                        <input type="checkbox" name="permissions[]" value="mod_configuracoes" class="perm-check rounded border-slate-700 bg-slate-900 text-brand-600 focus:ring-brand-500 w-4 h-4 cursor-pointer">
                        <span class="font-bold text-white">Configurações & Gestão de Usuários</span>
                    </label>
                </div>
            </div>

            <!-- SEÇÃO 2: RECURSOS ESPECIAIS & AÇÕES GRANULARES -->
            <div class="space-y-2 pt-3 border-t border-slate-800">
                <div class="flex items-center justify-between">
                    <label class="text-xs font-extrabold text-amber-300 flex items-center gap-2">
                        <i class="fa-solid fa-key text-amber-400"></i> Recursos Especiais & Permissões Granulares:
                    </label>
                    <span class="text-[10px] text-slate-400 font-mono">Ações de Execução</span>
                </div>

                <div class="grid grid-cols-1 sm:grid-cols-2 gap-2 text-xs text-slate-300">
                    <label class="flex items-center gap-2.5 p-2.5 bg-slate-950 rounded-xl border border-slate-800 cursor-pointer hover:bg-slate-800/40 transition">
                        <input type="checkbox" name="permissions[]" value="listen_recordings" class="perm-check rounded border-slate-700 bg-slate-900 text-amber-500 focus:ring-amber-500 w-4 h-4 cursor-pointer">
                        <span class="font-bold text-slate-200">🎧 Ouvir & Baixar Gravações</span>
                    </label>
                    <label class="flex items-center gap-2.5 p-2.5 bg-slate-950 rounded-xl border border-slate-800 cursor-pointer hover:bg-slate-800/40 transition">
                        <input type="checkbox" name="permissions[]" value="send_whatsapp" class="perm-check rounded border-slate-700 bg-slate-900 text-emerald-500 focus:ring-emerald-500 w-4 h-4 cursor-pointer">
                        <span class="font-bold text-slate-200">💬 Disparar Mensagens WhatsApp</span>
                    </label>
                    <label class="flex items-center gap-2.5 p-2.5 bg-slate-950 rounded-xl border border-slate-800 cursor-pointer hover:bg-slate-800/40 transition">
                        <input type="checkbox" name="permissions[]" value="manage_settings" class="perm-check rounded border-slate-700 bg-slate-900 text-purple-500 focus:ring-purple-500 w-4 h-4 cursor-pointer">
                        <span class="font-bold text-slate-200">⚙️ Editar / Salvar Configurações</span>
                    </label>
                    <label class="flex items-center gap-2.5 p-2.5 bg-slate-950 rounded-xl border border-slate-800 cursor-pointer hover:bg-slate-800/40 transition">
                        <input type="checkbox" name="permissions[]" value="schedule_reports" class="perm-check rounded border-slate-700 bg-slate-900 text-cyan-500 focus:ring-cyan-500 w-4 h-4 cursor-pointer">
                        <span class="font-bold text-slate-200">📅 Agendar Disparos de Relatório</span>
                    </label>
                    <label class="flex items-center gap-2.5 p-2.5 bg-slate-950 rounded-xl border border-slate-800 cursor-pointer hover:bg-slate-800/40 transition sm:col-span-2">
                        <input type="checkbox" name="permissions[]" value="click_to_call" class="perm-check rounded border-slate-700 bg-slate-900 text-blue-500 focus:ring-blue-500 w-4 h-4 cursor-pointer">
                        <span class="font-bold text-slate-200">📞 Executar Webphone & Click-to-Call</span>
                    </label>
                    <label class="flex items-center gap-2.5 p-2.5 bg-slate-950 rounded-xl border border-slate-800 cursor-pointer hover:bg-slate-800/40 transition sm:col-span-2">
                        <input type="checkbox" name="permissions[]" value="supervise_calls" class="perm-check rounded border-slate-700 bg-slate-900 text-purple-500 focus:ring-purple-500 w-4 h-4 cursor-pointer">
                        <span class="font-bold text-slate-200">👂 Supervisionar chamadas (escutar, sussurrar, intervir e derrubar)</span>
                    </label>
                    <label class="flex items-center gap-2.5 p-2.5 bg-slate-950 rounded-xl border border-slate-800 cursor-pointer hover:bg-slate-800/40 transition sm:col-span-2">
                        <input type="checkbox" name="permissions[]" value="ai_chat" class="perm-check rounded border-slate-700 bg-slate-900 text-blue-500 focus:ring-blue-500 w-4 h-4 cursor-pointer">
                        <span class="font-bold text-slate-200">🤖 Usar o Chat com IA (assistente)</span>
                    </label>
                </div>
            </div>

            <div id="user-form-error" class="hidden p-3 bg-rose-500/10 border border-rose-500/30 text-rose-300 rounded-xl text-xs font-bold flex items-center gap-2" role="alert">
                <i class="fa-solid fa-triangle-exclamation"></i> <span id="user-form-error-text"></span>
            </div>

            <div class="pt-3 flex justify-end gap-2 border-t border-slate-800">
                <button type="button" onclick="closeUserModal()" class="px-4 py-2 bg-slate-800 text-slate-300 hover:text-white rounded-xl text-xs font-bold transition">Cancelar</button>
                <button type="submit" class="px-5 py-2.5 bg-brand-600 hover:bg-brand-500 text-white rounded-xl text-xs font-extrabold transition shadow-lg shadow-brand-600/30 flex items-center gap-2">
                    <i class="fa-solid fa-floppy-disk"></i> Salvar Usuário & Vínculos
                </button>
            </div>
        </form>
    </div>
</div>

<script>
const PERMISSION_PRESETS = {
    'Administrador': [
        'mod_dashboard', 'mod_filas', 'mod_whatsapp', 'mod_relatorios', 'mod_configuracoes',
        'listen_recordings', 'send_whatsapp', 'manage_settings', 'schedule_reports', 'click_to_call', 'ai_chat', 'supervise_calls'
    ],
    'Supervisor': [
        'mod_dashboard', 'mod_filas', 'mod_whatsapp', 'mod_relatorios',
        'listen_recordings', 'send_whatsapp', 'schedule_reports', 'click_to_call', 'ai_chat', 'supervise_calls'
    ],
    'Usuário': [
        'mod_dashboard', 'mod_filas', 'click_to_call'
    ]
};

function updatePermissionsByRole(roleName) {
    const checks = document.querySelectorAll('.perm-check');
    const badgeTip = document.getElementById('role-badge-tip');

    if (roleName === 'Personalizado') {
        if (badgeTip) badgeTip.innerText = 'Seleção Livre';
        checks.forEach(chk => {
            chk.disabled = false;
        });
        return;
    }

    const activeList = PERMISSION_PRESETS[roleName] || [];
    if (badgeTip) badgeTip.innerText = 'Pré-definido (' + activeList.length + ' permissões)';

    checks.forEach(chk => {
        const isChecked = activeList.includes(chk.value);
        chk.checked = isChecked;
        chk.disabled = (roleName === 'Administrador');
    });
}

// Webphone só registra ramal WebRTC: com a opção marcada, os demais ficam "apagadinhos" e o usuário é avisado
function applyWebrtcDim() {
    const on = document.getElementById('form-user-webphone').checked;
    const sel = document.getElementById('form-user-extension');
    Array.prototype.forEach.call(sel.options, function (o) {
        const nao = o.getAttribute('data-webrtc') === '0';
        o.style.color = (on && nao) ? '#64748b' : '';
    });
    const w = document.getElementById('form-user-webphone-warn');
    const cur = sel.options[sel.selectedIndex];
    const isCustom = !!cur && cur.value === '__custom__';
    document.getElementById('wp-custom-box').classList.toggle('hidden', !isCustom);
    if (isCustom) {
        if (on) { w.style.display = 'none'; } else { w.textContent = 'Marque Habilitar Webphone para usar a conta personalizada.'; w.style.display = 'block'; }
        return;
    }
    if (on && cur && cur.value && cur.getAttribute('data-webrtc') === '0') {
        w.textContent = 'O ramal ' + cur.value + ' não está como WebRTC no PABX: o Webphone não vai registrar. Ative WebRTC nesse ramal ou escolha outro (os apagados não são WebRTC).';
        w.style.display = 'block';
    } else if (on && !cur.value) {
        w.textContent = 'Escolha o ramal acima: o Webphone usa o ramal vinculado.'; w.style.display = 'block';
    } else { w.style.display = 'none'; }
}
document.addEventListener('DOMContentLoaded', function () {
    document.getElementById('form-user-webphone').addEventListener('change', applyWebrtcDim);
    document.getElementById('form-user-extension').addEventListener('change', applyWebrtcDim);
});

// Conta personalizada do Webphone (a senha nunca vem para a tela: só a indicação de que já existe)
function fillWpCustom(u) {
    document.getElementById('form-wp-host').value = u.wp_host || '';
    document.getElementById('form-wp-port').value = u.wp_port || 8089;
    document.getElementById('form-wp-user').value = u.wp_user || '';
    document.getElementById('form-wp-pass').value = '';
    document.getElementById('form-wp-pass-note').style.display = u.wp_pass_set ? 'block' : 'none';
}

function openAddUserModal() {
    document.getElementById('user-modal-title').innerText = 'Criar Novo Usuário';
    document.getElementById('form-user-id').value = '0';
    document.getElementById('form-user-password').value = '';
    document.getElementById('form-user-name').value = '';
    document.getElementById('form-user-email').value = '';
    document.getElementById('form-user-role').value = 'Administrador';
    document.getElementById('form-user-extension').value = '';
    document.getElementById('form-user-webphone').checked = false;
    fillWpCustom({});
    applyWebrtcDim();
    document.getElementById('form-user-whatsapp').value = '';
    
    updatePermissionsByRole('Administrador');
    document.getElementById('modal-user-form').classList.remove('hidden');
}

function openEditUserModal(u) {
    document.getElementById('user-modal-title').innerText = `Editar Usuário: ${u.name}`;
    document.getElementById('form-user-id').value = u.id;
    document.getElementById('form-user-password').value = '';
    document.getElementById('form-user-name').value = u.name || '';
    document.getElementById('form-user-email').value = u.email || '';
    document.getElementById('form-user-role').value = u.role || 'Administrador';
    document.getElementById('form-user-extension').value = parseInt(u.wp_custom || 0, 10) === 1 ? '__custom__' : (u.extension || '');
    document.getElementById('form-user-whatsapp').value = u.whatsapp || '';
    document.getElementById('form-user-webphone').checked = parseInt(u.webphone || 0, 10) === 1;
    fillWpCustom(u);
    applyWebrtcDim();

    // Marcar checkboxes salva no banco
    const checks = document.querySelectorAll('.perm-check');
    const plist = u.permissions_list || u.permissions || [];
    
    if (u.role === 'Administrador') {
        updatePermissionsByRole('Administrador');
    } else if (u.role === 'Personalizado') {
        checks.forEach(chk => {
            chk.disabled = false;
            chk.checked = plist.includes(chk.value);
        });
        if (document.getElementById('role-badge-tip')) document.getElementById('role-badge-tip').innerText = 'Seleção Customizada';
    } else {
        updatePermissionsByRole(u.role);
    }

    document.getElementById('modal-user-form').classList.remove('hidden');
}

function closeUserModal() {
    document.getElementById('modal-user-form').classList.add('hidden');
    showUserFormError('');
}

// Erro dentro da própria janela do cadastro (perto do botão Salvar), com foco no campo com problema
function showUserFormError(msg, fieldId) {
    const box = document.getElementById('user-form-error');
    if (!box) return;
    document.getElementById('user-form-error-text').innerText = msg || '';
    box.classList.toggle('hidden', !msg);
    if (msg) {
        box.scrollIntoView({ block: 'center', behavior: 'smooth' });
        const f = fieldId ? document.getElementById(fieldId) : null;
        if (f) { try { f.focus({ preventScroll: true }); } catch (e) { f.focus(); } }
    }
}

const __USER_EMAILS = <?php $___em = []; foreach ($system_users as $___u) { $___em[] = ['id' => (int)$___u['id'], 'email' => strtolower((string)$___u['email'])]; } echo json_encode($___em); ?>;

// Confere tudo antes de enviar; qualquer problema aparece na mesma janela e nada é enviado
function validateUserForm(ev) {
    const val = id => (document.getElementById(id) || {}).value || '';
    const uid = parseInt(val('form-user-id'), 10) || 0;
    const name = val('form-user-name').trim();
    const email = val('form-user-email').trim();
    const pass = val('form-user-password');
    let err = '', field = '';
    if (!name) { err = 'Informe o nome completo.'; field = 'form-user-name'; }
    else if (!email) { err = 'Informe o e-mail / login do usuário.'; field = 'form-user-email'; }
    else if (/\s/.test(email)) { err = 'O e-mail / login não pode ter espaços.'; field = 'form-user-email'; }
    else if (__USER_EMAILS.some(x => x.email === email.toLowerCase() && x.id !== uid)) { err = "O e-mail / login '" + email + "' já está cadastrado em outro usuário."; field = 'form-user-email'; }
    else if (uid === 0 && pass.length < 8) { err = 'Defina uma senha de acesso com no mínimo 8 caracteres para o novo usuário.'; field = 'form-user-password'; }
    else if (uid > 0 && pass !== '' && pass.length < 8) { err = 'A senha deve ter no mínimo 8 caracteres (ou deixe em branco para manter a atual).'; field = 'form-user-password'; }
    else if (val('form-user-extension') === '__custom__') {
        if (!val('form-wp-host').trim()) { err = 'Conta personalizada: informe o domínio ou IP do outro servidor.'; field = 'form-wp-host'; }
        else if (!val('form-wp-user').trim()) { err = 'Conta personalizada: informe o usuário (ramal) do outro servidor.'; field = 'form-wp-user'; }
    }
    if (err) { if (ev && ev.preventDefault) ev.preventDefault(); showUserFormError(err, field); return false; }
    showUserFormError('');
    return true;
}

// Reabre a janela com o que o usuário digitou quando o servidor recusa o cadastro (o erro aparece dentro dela)
function restoreUserForm(d, msg) {
    if (parseInt(d.id, 10) > 0) {
        openEditUserModal({ id: d.id, name: d.name, email: d.email, role: d.role, extension: d.extension, whatsapp: d.whatsapp, webphone: d.webphone,
            wp_custom: d.wp_custom, wp_host: d.wp_host, wp_port: d.wp_port, wp_user: d.wp_user, permissions_list: d.permissions || [] });
        document.getElementById('user-modal-title').innerText = 'Editar Usuário: ' + (d.name || '');
    } else {
        openAddUserModal();
        document.getElementById('form-user-name').value = d.name || '';
        document.getElementById('form-user-email').value = d.email || '';
        document.getElementById('form-user-role').value = d.role || 'Administrador';
        updatePermissionsByRole(d.role || 'Administrador');
        document.getElementById('form-user-extension').value = parseInt(d.wp_custom || 0, 10) === 1 ? '__custom__' : (d.extension || '');
        document.getElementById('form-user-whatsapp').value = d.whatsapp || '';
        document.getElementById('form-user-webphone').checked = parseInt(d.webphone || 0, 10) === 1;
        fillWpCustom(d);
        applyWebrtcDim();
        if ((d.role || '') !== 'Administrador') {
            const plist = d.permissions || [];
            document.querySelectorAll('.perm-check').forEach(c => { if (d.role === 'Personalizado') c.checked = plist.includes(c.value); });
        }
    }
    showUserFormError(msg, '');
}
</script>
<?php if ($modal_error !== ''): ?>
<script>window.addEventListener('load', function () { restoreUserForm(<?php echo json_encode($modal_data, JSON_UNESCAPED_UNICODE | JSON_HEX_TAG | JSON_HEX_AMP); ?>, <?php echo json_encode($modal_error, JSON_UNESCAPED_UNICODE | JSON_HEX_TAG | JSON_HEX_AMP); ?>); });</script>
<?php endif; ?>
