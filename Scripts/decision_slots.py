"""Read multiple Mapika option scores from one decode after a shared prefill."""
import ctypes as c
import string


def ints(values):
    return (c.c_int * len(values))(*values)


class Slots:
    def __init__(self, data, model, layout):
        self.layout = layout
        self.lib = c.CDLL(str(data / "slots.dylib"))
        self.lib.stop_slots.restype = None
        weights, = data.glob(f"decider-{model}-*-Q4_K_M.gguf")
        if self.lib.start_slots(bytes(weights)):
            raise RuntimeError("Cannot initialize llama.cpp")
        self.buf = (c.c_int * 4096)()
        alphabet = string.ascii_uppercase
        names = list(alphabet) + [a + b for a in alphabet for b in alphabet]
        self.labels = []
        self.tokens = []
        for name in names:
            ids = self.encode(name)
            if len(ids) == 1:
                self.labels.append(name)
                self.tokens.append(ids[0])
            if len(self.labels) == 255:
                break
        self.cached = []

    def encode(self, text):
        n = self.lib.encode_text(text.encode(), self.buf)
        if n < 0:
            raise ValueError("Input exceeds token buffer")
        return self.buf[:n]

    def block(self, head, options, tail):
        if len(options) > len(self.labels):
            raise ValueError("Menu exceeds label capacity")
        if len(options) <= 10:
            body = "".join(f"\n({self.labels[i]}) {o}" for i, o in enumerate(options))
            return self.encode(head + body + tail)
        tokens = self.encode(head)
        for i, item in enumerate(options):
            tokens += self.encode("\n(") + [self.tokens[i]] + self.encode(") " + item)
        return tokens + self.encode(tail)

    def render(self, x, questions):
        schema = self.layout == "schema"
        chunk = []
        slots = []
        for i, (question, options) in enumerate(questions, 1):
            sep = "" if schema and i == 1 else "\n\n"
            head = f"{sep}Question {i}: {question}\nOptions:"
            chunk += self.block(head, options, "" if schema else f"\nAnswer {i}: (")
            if not schema:
                slots.append(len(chunk)-1)
        # Swift appends query-dependent hints after the stable window text.
        # Only the latter belongs in the prefill.
        screen = self.screen if x["screen"].startswith(self.screen) else x["screen"]
        extra = x["screen"][len(screen):]
        screen += "\nHistory: " + " / ".join(x["history"])
        if schema:
            prefix = chunk + self.encode("\n\nContext:\n") + self.encode(screen)
            suffix = self.encode(extra + "\nUser: " + x["words"])
            for i in range(1, len(questions)+1):
                suffix += self.encode(("\n\n" if i == 1 else "\n") + f"Answer {i}: (")
                slots.append(len(suffix)-1)
        else:
            prefix = self.encode("Context:\n" + screen)
            user = self.encode(extra + "\nUser: " + x["words"])
            suffix = user + chunk
            slots = [len(user)+k for k in slots]
        return prefix, suffix, slots

    def run(self, x, questions, preload=False):
        if preload:
            self.screen = x["screen"]
        prefix, suffix, slots = self.render(x, questions)
        if preload:
            self.cached = prefix
            rc = self.lib.read_slots(ints(prefix), len(prefix), None, 0, None, 0, None, 0)
            if rc != len(prefix):
                raise RuntimeError(f"Preload failed {rc}")
            return
        # A query can add controls. Never use a stale screen or menu.
        if self.cached != prefix:
            slots = [k + len(prefix) for k in slots]
            suffix = prefix + suffix
        width = max(len(opts) for _, opts in questions)
        output = (c.c_float * (len(slots) * width))()
        cached = self.lib.read_slots(ints(suffix), len(suffix), ints(slots), len(slots),
                                     ints(self.tokens), width, output, int(self.cached == prefix))
        if cached < 0:
            raise RuntimeError(f"Decode failed {cached}")
        print("TOKENS", cached, len(suffix), "SLOTS", len(slots), flush=True)
        answers = {}
        for i, (question, opts) in enumerate(questions):
            best = max(range(len(opts)), key=lambda j: output[i*width+j])
            answers[question] = opts[best]
        return answers
