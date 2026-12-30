def _gen_header(ctx):
    out = ctx.actions.declare_file("real_inc/foo.h")
    ctx.actions.run_shell(outputs = [out], command = "printf '#define FOO_EXPECTED 1\\n' > '%s'" % out.path)
    return [DefaultInfo(files = depset([out]))]


gen_header = rule(implementation = _gen_header)


def _symlink_header(ctx):
    link = ctx.actions.declare_file("virtual_inc/foo.h")
    ctx.actions.symlink(output = link, target_file = ctx.file.src)
    return [DefaultInfo(files = depset([link]))]


symlink_header = rule(
    attrs = {"src": attr.label(allow_single_file = True)},
    implementation = _symlink_header,
)


def _fallback_header(ctx):
    out = ctx.actions.declare_file("fallback_inc/foo.h")
    ctx.actions.write(out, '#error "BUG REPRODUCED: virtual_inc/foo.h vanished during plantSymlink(); fell back to fallback_inc/foo.h"\n')
    return [DefaultInfo(files = depset([out]))]


fallback_header = rule(implementation = _fallback_header)


def _trigger_rewind(ctx):
    out = ctx.actions.declare_file("trigger.stamp")
    ctx.actions.run_shell(inputs = [ctx.file.hdr], outputs = [out], command = "cat '%s' > '%s'" % (ctx.file.hdr.path, out.path))
    return [DefaultInfo(files = depset([out]))]


trigger_rewind = rule(
    attrs = {"hdr": attr.label(allow_single_file = True)},
    implementation = _trigger_rewind,
)


def _compile_consumer(ctx):
    src = ctx.actions.declare_file(ctx.label.name + ".c")
    out = ctx.actions.declare_file(ctx.label.name + ".o")
    # Distinct relative spellings of the single foo.h force the compiler to re-open
    # virtual_inc/foo.h instead of reusing its in-memory FileEntry cache.
    includes = "".join(['#include "%sfoo.h"\n' % ("./" * i) for i in range(64)])
    ctx.actions.write(src, includes + "int %s = FOO_EXPECTED;\n" % ctx.label.name)
    ctx.actions.run_shell(
        inputs = [src, ctx.file.hdr, ctx.file.fallback_hdr, ctx.file.after],
        outputs = [out],
        command = (
            'CC="${CC:-$(command -v cc || command -v clang || command -v gcc)}"; ' +
            'for _ in $(seq 1 10); do "$CC" -fsyntax-only -I \'%s\' -isystem \'%s\' \'%s\' || exit 1; done; ' +
            "touch '%s'"
        ) % (ctx.file.hdr.dirname, ctx.file.fallback_hdr.dirname, src.path, out.path),
        use_default_shell_env = True,
    )
    return [DefaultInfo(files = depset([out]))]


compile_consumer = rule(
    attrs = {
        "hdr": attr.label(allow_single_file = True),
        "fallback_hdr": attr.label(allow_single_file = True),
        "after": attr.label(allow_single_file = True),
    },
    implementation = _compile_consumer,
)
