fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'redline_ecu'
author 'Redline Dev'
description 'Free realistic ECU tuning laptop (standalone, QBCore, ESX): live data, boost/timing/fuel maps, knock, engine damage, pops & bangs, launch control and datalogs'
version '1.0.0'

shared_script 'config.lua'

client_script 'client/main.lua'
server_scripts {
    'server/bridge.lua',
    'server/main.lua',
}

ui_page 'html/index.html'

files {
    'html/index.html',
    'html/style.css',
    'html/app.js',
}
