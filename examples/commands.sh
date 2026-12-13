# Example project commands. Copy selected functions into the user section.
cmd_show_target() { # Print shared target defaults (demo for --target).
    printf 'target=%s\n' "$target"
    printf 'target_dir=%s\n' "$target_dir"
}

cmd_hello()  # hi -> Say hello.
{
    echo "hello"
}

# st -> Show status.
cmd_status()
{
    echo 'status'
}

cmd_deploy()
# d -> Deploy.
{
    echo 'deploy'
}

cmd_doc()
{
    echo 'doc'
}
