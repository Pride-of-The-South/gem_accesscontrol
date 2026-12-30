fx_version 'cerulean'
game 'gta5'

name 'gem_accesscontrol'
author 'GoPostal / GEM Dev'
description 'Low-resmon SQL-synced access control for all enterable building doors, roller doors, and shop staff doors (gem_interaction handle locks, lockpick/force-open, ewe-ui /accesscontrol dev menu)'
version '1.0.0'

dependencies {
    'gem_interaction',
}

shared_scripts {
    'config.lua',
}

server_scripts {
    'server/main.lua',
}

client_scripts {
    'client/main.lua',
    'client/devmenu.lua',
}
