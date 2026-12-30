// Mesmo tema do painel (includes/header.php), so para as imagens do manual
const R = require('path').resolve(process.env.REPO || (__dirname + '/../../..'), 'src/front_api/pabx_panel');
module.exports = { darkMode: 'class', content: [R + '/**/*.php'], theme: { extend: { colors: { brand: { 300: '#a5b4fc', 400: '#818cf8', 500: '#6366f1', 600: '#4f46e5' } } } } };
