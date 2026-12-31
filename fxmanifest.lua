fx_version 'cerulean'
game 'gta5'

name 'gem_accesscontrol'
author 'GoPostal / GEM Dev'
description 'Low-resmon SQL-synced access control & building security NUI for MLOs and player-owned properties'
version '2.0.0'

dependencies {
    'gem_interaction',
}

ui_page 'web/index.html'

files {
    'web/index.html',
    'web/style.css',
    'web/app.js',
    'web/inter.woff2',
}

shared_scripts {
    'config.lua',
    'buildings.lua',
}

server_scripts {
    'server/main.lua',
}

client_scripts {
    'client/main.lua',
    'client/devmenu.lua',
    'client/building_ui.lua',
}
