"""What tools/build.py runs, one module for each part of the project. A
module holds its steps (cmd_*), and add_commands() gives them their names
and options; cli.py puts them together. Modules import each other in one
direction only: core, then server, proto, version and native, then spaces
and app, then tests and the rest."""
