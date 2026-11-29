import re
from datetime import datetime, timedelta, timezone
from decimal import Decimal, InvalidOperation
from functools import wraps

from jinja2 import Undefined
from flask import abort, flash, redirect, request, session, url_for


def agora():
    return datetime.now(timezone.utc).replace(tzinfo=None) - timedelta(hours=3)


def somente_digitos(texto):
    return re.sub(r"\D", "", texto or "")


def cpf_valido(cpf):
    cpf = somente_digitos(cpf)
    if len(cpf) != 11 or cpf == cpf[0] * 11:
        return False
    digitos = [int(c) for c in cpf]
    for pos in (9, 10):
        soma = sum(digitos[i] * (pos + 1 - i) for i in range(pos))
        resto = (soma * 10) % 11
        if (0 if resto == 10 else resto) != digitos[pos]:
            return False
    return True


def texto(campo):
    valor = (request.form.get(campo) or "").strip()
    return valor or None


def decimal_br(valor):
    if valor is None:
        return None
    valor = valor.strip().replace("R$", "").replace(" ", "")
    if "," in valor:
        valor = valor.replace(".", "").replace(",", ".")
    try:
        numero = Decimal(valor)
    except InvalidOperation:
        return None
    return numero if numero.is_finite() else None


def datetime_local(valor):
    try:
        return datetime.strptime(valor, "%Y-%m-%dT%H:%M") if valor else None
    except ValueError:
        return None


def moeda(valor):
    valor = Decimal(valor or 0)
    inteiro, centavos = f"{valor:,.2f}".split(".")
    return f"R$ {inteiro.replace(',', '.')},{centavos}"


def data_hora(valor, formato="%d/%m/%Y %H:%M"):
    return valor.strftime(formato) if valor else ""


def hora(valor):
    if valor is None or isinstance(valor, Undefined):
        return ""
    if isinstance(valor, str):
        return valor[:5]
    if isinstance(valor, timedelta):
        minutos = int(valor.total_seconds()) // 60
        return f"{minutos // 60:02d}:{minutos % 60:02d}"
    return valor.strftime("%H:%M")


def duracao(valor):
    minutos = int(valor.total_seconds()) // 60
    return f"{minutos // 60}h{minutos % 60:02d}"


def cpf_formatado(cpf):
    cpf = cpf or ""
    return f"{cpf[:3]}.{cpf[3:6]}.{cpf[6:9]}-{cpf[9:]}" if len(cpf) == 11 else cpf


def registrar_filtros(app):
    app.jinja_env.filters.update(
        moeda=moeda, data_hora=data_hora, hora=hora, duracao=duracao, cpf=cpf_formatado)


def ator():
    return session.get("email")


def exige_perfil(*perfis):
    def decorador(func):
        @wraps(func)
        def envolvida(*args, **kwargs):
            if not session.get("email"):
                flash("Entre com sua conta para continuar.", "aviso")
                return redirect(url_for("auth.login", proximo=request.full_path.rstrip("?")))
            if session.get("tipo") not in perfis:
                abort(403)
            return func(*args, **kwargs)
        return envolvida
    return decorador
