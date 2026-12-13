# Example project commands. Copy selected functions into the user section.
cmd_show_target() { # Print optional --target and --target-dir values.
    printf 'target=%s\n' "${target:-}"
    printf 'target_dir=%s\n' "${target_dir:-}"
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
