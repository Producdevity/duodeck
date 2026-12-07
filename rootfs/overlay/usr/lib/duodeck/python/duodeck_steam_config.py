# SPDX-License-Identifier: GPL-3.0-or-later
# Adapted from DroidDeck tools/linuxfs/overlay/usr/local/bin/droiddeck-steam-ui-scale (Droid-Deck/DroidDeck, GPL-3.0).
"""Reads and edits Steam's config/config.vdf as text, so the rest of the file stays as Steam wrote it. For the programs
that change it while Steam is not running (duodeck-steam-ui-scale, duodeck-steam-brightness)."""
import os
import re
import tempfile

TOKEN = re.compile(r'\s+|//[^\n]*|"(?:\\.|[^"\\])*"|[{}]')


class Block:
    def __init__(self, pairs, end, offsets):
        self.pairs, self.end, self.offsets = pairs, end, offsets

    def get(self, name):
        matches = [value for key, value in self.pairs if key.lower() == name.lower()]
        if len(matches) > 1:
            raise ValueError("duplicate setting " + name)
        return matches[0] if matches else None

    def offset(self, name):
        return next(at for (key, _), at in zip(self.pairs, self.offsets) if key.lower() == name.lower())


def parse(text):
    tokens, position = [], 0
    for match in TOKEN.finditer(text):
        if match.start() != position:
            raise ValueError("invalid config.vdf")
        position = match.end()
        token = match.group()
        if not token.isspace() and not token.startswith('//'):
            tokens.append((token, match.start()))
    if position != len(text):
        raise ValueError("invalid config.vdf")

    def block(index, nested=False):
        pairs, offsets = [], []
        while index < len(tokens):
            token, offset = tokens[index]
            if token == '}':
                if not nested:
                    raise ValueError("unexpected closing brace")
                return Block(pairs, offset, offsets), index + 1
            if not token.startswith('"') or index + 1 == len(tokens):
                raise ValueError("missing config value")
            value, at = tokens[index + 1]
            index += 2
            if value == '{':
                value, index = block(index, True)
            elif value.startswith('"'):
                value = value[1:-1]
            else:
                raise ValueError("invalid config value")
            pairs.append((token[1:-1], value))
            offsets.append(at)
        if nested:
            raise ValueError("unclosed config block")
        return Block(pairs, len(text), offsets), index

    return block(0)[0]


def insert(text, end, depth, lines):
    at = text.rfind('\n', 0, end) + 1
    lead = ''
    if text[at:end].strip():
        at, lead = end, '\n'
    return text[:at] + lead + ''.join('\t' * depth + line + '\n' for line in lines) + text[at:]


def set_value(text, path, key, value):
    """Sets key to value in the block at path (from the file's top level), creating what is missing."""
    block, depth = parse(text), 0
    for index, name in enumerate(path):
        child = block.get(name)
        if not isinstance(child, Block):
            lines = []
            for level, inner in enumerate(path[index:]):
                lines += ['\t' * level + '"' + inner + '"', '\t' * level + '{']
            lines.append('\t' * (len(path) - index) + f'"{key}"\t\t"{value}"')
            lines += ['\t' * level + '}' for level in range(len(path) - index - 1, -1, -1)]
            return insert(text, block.end, depth, lines)
        block, depth = child, depth + 1
    if block.get(key) is None:
        return insert(text, block.end, depth, [f'"{key}"\t\t"{value}"'])
    at = block.offset(key)
    return text[:at] + f'"{value}"' + text[text.index('"', at + 1) + 1:]


def get_value(text, path, key):
    block = parse(text)
    for name in path:
        block = block.get(name)
        if not isinstance(block, Block):
            return None
    value = block.get(key)
    return value if isinstance(value, str) else None


def write(path, text):
    fd, temporary = tempfile.mkstemp(prefix='.' + path.name, dir=path.parent)
    try:
        with os.fdopen(fd, 'w') as output:
            output.write(text)
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)
