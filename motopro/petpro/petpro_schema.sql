-- ==============================================================================
-- PETPRO SaaS - SCHEMA COMPLETO MULTI-TENANT (SUPABASE)
-- Execute este script no SQL Editor do seu novo projeto Supabase.
-- ==============================================================================

-- 1. LOJAS / PET SHOPS (TENANTS)
CREATE TABLE IF NOT EXISTS public.oficinas (
    id UUID PRIMARY KEY,
    nome_fantasia TEXT NOT NULL DEFAULT 'Meu PetShop',
    logo_url TEXT,
    whatsapp TEXT,
    endereco TEXT,
    cidade TEXT DEFAULT 'Brasil',
    chave_pix TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 2. PERFIS DE USUÁRIOS (DONOS E COLABORADORES)
CREATE TABLE IF NOT EXISTS public.perfis (
    id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    oficina_id UUID NOT NULL,
    nome TEXT NOT NULL,
    email TEXT,
    cargo TEXT NOT NULL DEFAULT 'colaborador', -- 'admin' | 'colaborador'
    ativo BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Trigger automática para criar loja + perfil quando um dono se cadastra pelo login.html
CREATE OR REPLACE FUNCTION public.handle_new_user_petpro()
RETURNS TRIGGER AS $$
DECLARE
    v_oficina_id UUID;
    v_nome TEXT;
    v_nome_loja TEXT;
    v_cargo TEXT;
BEGIN
    v_nome := COALESCE(NEW.raw_user_meta_data->>'nome_dono', split_part(NEW.email, '@', 1));
    v_nome_loja := COALESCE(NEW.raw_user_meta_data->>'nome_oficina', 'Meu PetShop');
    v_cargo := COALESCE(NEW.raw_user_meta_data->>'cargo', 'admin');

    IF NEW.raw_user_meta_data->>'oficina_id' IS NOT NULL THEN
        v_oficina_id := (NEW.raw_user_meta_data->>'oficina_id')::UUID;
    ELSE
        v_oficina_id := NEW.id;
        INSERT INTO public.oficinas (id, nome_fantasia)
        VALUES (v_oficina_id, v_nome_loja)
        ON CONFLICT (id) DO NOTHING;
    END IF;

    INSERT INTO public.perfis (id, oficina_id, nome, email, cargo, ativo)
    VALUES (NEW.id, v_oficina_id, v_nome, NEW.email, v_cargo, TRUE)
    ON CONFLICT (id) DO NOTHING;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

DROP TRIGGER IF EXISTS on_auth_user_created_petpro ON auth.users;
CREATE TRIGGER on_auth_user_created_petpro
AFTER INSERT ON auth.users
FOR EACH ROW EXECUTE FUNCTION public.handle_new_user_petpro();

-- Função auxiliar para RLS
CREATE OR REPLACE FUNCTION public.minha_oficina_id()
RETURNS UUID
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT oficina_id FROM public.perfis WHERE id = auth.uid() LIMIT 1;
$$;

-- 3. TUTORES (CLIENTES)
CREATE TABLE IF NOT EXISTS public.clientes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    oficina_id UUID NOT NULL REFERENCES public.oficinas(id) ON DELETE CASCADE,
    nome TEXT NOT NULL,
    telefone TEXT,
    divida NUMERIC(12,2) NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT clientes_oficina_telefone_unique UNIQUE (oficina_id, telefone)
);

-- 4. PETS (ANIMAIS VINCULADOS AO TUTOR)
CREATE TABLE IF NOT EXISTS public.pets (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    oficina_id UUID NOT NULL REFERENCES public.oficinas(id) ON DELETE CASCADE,
    cliente_id UUID NOT NULL REFERENCES public.clientes(id) ON DELETE CASCADE,
    nome TEXT NOT NULL,
    especie TEXT DEFAULT 'Cão',
    raca TEXT,
    cor TEXT,
    peso TEXT,
    porte TEXT DEFAULT 'Médio',
    sexo TEXT,
    observacoes TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 5. ESTOQUE (PRODUTOS, RAÇÕES E MEDICAMENTOS)
CREATE TABLE IF NOT EXISTS public.estoque (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    oficina_id UUID NOT NULL REFERENCES public.oficinas(id) ON DELETE CASCADE,
    descricao TEXT NOT NULL,
    codigo_qr TEXT,
    categoria TEXT DEFAULT 'Geral', -- 'Medicamento' | 'Ração' | 'Acessório' | 'Higiene' | 'Geral'
    principio_ativo TEXT,
    faixa_peso TEXT,
    validade DATE,
    foto_url TEXT,
    qtd NUMERIC(12,3) NOT NULL DEFAULT 0, -- Suporta venda fracionada (ex: 0.5 kg)
    custo NUMERIC(12,2) NOT NULL DEFAULT 0,
    margem NUMERIC(8,2) NOT NULL DEFAULT 0,
    preco_venda NUMERIC(12,2) NOT NULL DEFAULT 0,
    preco_atacado NUMERIC(12,2) NOT NULL DEFAULT 0,
    fornecedor TEXT,
    data_compra DATE,
    local_armazenamento TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 6. SERVIÇOS (BANHO, TOSA, CONSULTA, VACINAÇÃO)
CREATE TABLE IF NOT EXISTS public.servicos (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    oficina_id UUID NOT NULL REFERENCES public.oficinas(id) ON DELETE CASCADE,
    descricao TEXT NOT NULL,
    valor NUMERIC(12,2) NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 7. ATENDIMENTOS / VENDAS / BANHO & TOSA
CREATE TABLE IF NOT EXISTS public.ordens_servico (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    oficina_id UUID NOT NULL REFERENCES public.oficinas(id) ON DELETE CASCADE,
    numero_os INTEGER,
    data_criacao DATE NOT NULL DEFAULT CURRENT_DATE,
    cliente_id UUID REFERENCES public.clientes(id) ON DELETE SET NULL,
    pet_id UUID REFERENCES public.pets(id) ON DELETE SET NULL,
    pet_nome TEXT,
    avaria TEXT, -- Observações do atendimento / alergias
    checklist JSONB DEFAULT '{}'::jsonb,
    fotos_vistoria JSONB DEFAULT '[]'::jsonb,
    total NUMERIC(12,2) NOT NULL DEFAULT 0,
    desconto NUMERIC(12,2) NOT NULL DEFAULT 0,
    pagamentos JSONB DEFAULT '[]'::jsonb,
    metodo TEXT DEFAULT 'Dinheiro',
    status TEXT NOT NULL DEFAULT 'Na Fila',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT ordens_servico_oficina_numero_unique UNIQUE (oficina_id, numero_os)
);

-- Trigger de numeração sequencial por loja
CREATE OR REPLACE FUNCTION public.gerar_numero_os()
RETURNS TRIGGER AS $$
BEGIN
    IF NEW.numero_os IS NULL THEN
        PERFORM pg_advisory_xact_lock(hashtext(NEW.oficina_id::text));
        SELECT COALESCE(MAX(numero_os), 0) + 1
          INTO NEW.numero_os
          FROM public.ordens_servico
         WHERE oficina_id = NEW.oficina_id;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_gerar_numero_os ON public.ordens_servico;
CREATE TRIGGER trg_gerar_numero_os
BEFORE INSERT ON public.ordens_servico
FOR EACH ROW EXECUTE FUNCTION public.gerar_numero_os();

-- 8. ITENS DO ATENDIMENTO (COM QTD DECIMAL PARA VENDA FRACIONADA)
CREATE TABLE IF NOT EXISTS public.os_itens (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    os_id UUID NOT NULL REFERENCES public.ordens_servico(id) ON DELETE CASCADE,
    tipo TEXT NOT NULL, -- 'peca' (produto) | 'servico'
    item_id UUID,
    descricao TEXT NOT NULL,
    qtd NUMERIC(12,3) NOT NULL DEFAULT 1,
    preco_unitario NUMERIC(12,2) NOT NULL DEFAULT 0,
    custo NUMERIC(12,2) NOT NULL DEFAULT 0,
    is_atacado BOOLEAN NOT NULL DEFAULT FALSE
);

-- 9. AGENDA (BANHO & TOSA / VETERINÁRIO)
CREATE TABLE IF NOT EXISTS public.agendamentos (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    oficina_id UUID NOT NULL REFERENCES public.oficinas(id) ON DELETE CASCADE,
    data DATE NOT NULL,
    hora TEXT NOT NULL,
    cliente_id UUID REFERENCES public.clientes(id) ON DELETE SET NULL,
    cliente_nome TEXT,
    pet_nome TEXT,
    servico TEXT,
    status TEXT NOT NULL DEFAULT 'Agendado',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 10. FORNECEDORES E COMPRAS B2B
CREATE TABLE IF NOT EXISTS public.fornecedores (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    oficina_id UUID NOT NULL REFERENCES public.oficinas(id) ON DELETE CASCADE,
    nome TEXT NOT NULL,
    cnpj TEXT,
    telefone TEXT,
    email TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.compras (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    oficina_id UUID NOT NULL REFERENCES public.oficinas(id) ON DELETE CASCADE,
    data DATE NOT NULL DEFAULT CURRENT_DATE,
    fornecedor_id UUID REFERENCES public.fornecedores(id) ON DELETE SET NULL,
    fornecedor_nome TEXT,
    total NUMERIC(12,2) NOT NULL DEFAULT 0,
    status TEXT NOT NULL DEFAULT 'Pendente',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.compras_itens (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    compra_id UUID NOT NULL REFERENCES public.compras(id) ON DELETE CASCADE,
    peca_id UUID REFERENCES public.estoque(id) ON DELETE SET NULL,
    descricao TEXT NOT NULL,
    qtd NUMERIC(12,3) NOT NULL DEFAULT 1,
    custo NUMERIC(12,2) NOT NULL DEFAULT 0
);

-- 11. CAIXA (SALDO + AUDITORIA / FECHAMENTO)
CREATE TABLE IF NOT EXISTS public.caixa_saldos (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    oficina_id UUID NOT NULL UNIQUE REFERENCES public.oficinas(id) ON DELETE CASCADE,
    saldo NUMERIC(12,2) NOT NULL DEFAULT 0,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.caixa_movimentacoes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    oficina_id UUID NOT NULL REFERENCES public.oficinas(id) ON DELETE CASCADE,
    tipo TEXT NOT NULL,
    valor NUMERIC(12,2) NOT NULL DEFAULT 0,
    forma_pagamento TEXT DEFAULT 'Dinheiro',
    motivo TEXT,
    usuario_nome TEXT,
    usuario_id UUID,
    os_id TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 12. RPC PÚBLICA SEGURA PARA RASTREIO DO BANHO & TOSA (SEM LOGIN)
CREATE OR REPLACE FUNCTION public.consultar_rastreio_os(p_os_id text)
RETURNS TABLE (
    id text,
    numero_os integer,
    pet_nome text,
    status text
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
    SELECT
        o.id::text,
        o.numero_os,
        o.pet_nome,
        o.status
    FROM public.ordens_servico o
    WHERE o.id::text = p_os_id
    LIMIT 1;
$$;

GRANT EXECUTE ON FUNCTION public.consultar_rastreio_os(text) TO anon, authenticated;

-- 13. ROW-LEVEL SECURITY (RLS) EM TODAS AS TABELAS
ALTER TABLE public.oficinas ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.perfis ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.clientes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.estoque ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.servicos ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ordens_servico ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.os_itens ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.agendamentos ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.fornecedores ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.compras ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.compras_itens ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.caixa_saldos ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.caixa_movimentacoes ENABLE ROW LEVEL SECURITY;

CREATE POLICY "oficinas_all" ON public.oficinas FOR ALL TO authenticated USING (id = public.minha_oficina_id()) WITH CHECK (id = public.minha_oficina_id());
CREATE POLICY "perfis_all" ON public.perfis FOR ALL TO authenticated USING (oficina_id = public.minha_oficina_id() OR id = auth.uid()) WITH CHECK (oficina_id = public.minha_oficina_id() OR id = auth.uid());
CREATE POLICY "clientes_all" ON public.clientes FOR ALL TO authenticated USING (oficina_id = public.minha_oficina_id()) WITH CHECK (oficina_id = public.minha_oficina_id());
CREATE POLICY "pets_all" ON public.pets FOR ALL TO authenticated USING (oficina_id = public.minha_oficina_id()) WITH CHECK (oficina_id = public.minha_oficina_id());
CREATE POLICY "estoque_all" ON public.estoque FOR ALL TO authenticated USING (oficina_id = public.minha_oficina_id()) WITH CHECK (oficina_id = public.minha_oficina_id());
CREATE POLICY "servicos_all" ON public.servicos FOR ALL TO authenticated USING (oficina_id = public.minha_oficina_id()) WITH CHECK (oficina_id = public.minha_oficina_id());
CREATE POLICY "os_all" ON public.ordens_servico FOR ALL TO authenticated USING (oficina_id = public.minha_oficina_id()) WITH CHECK (oficina_id = public.minha_oficina_id());
CREATE POLICY "os_itens_all" ON public.os_itens FOR ALL TO authenticated USING (EXISTS (SELECT 1 FROM public.ordens_servico o WHERE o.id = os_id AND o.oficina_id = public.minha_oficina_id())) WITH CHECK (EXISTS (SELECT 1 FROM public.ordens_servico o WHERE o.id = os_id AND o.oficina_id = public.minha_oficina_id()));
CREATE POLICY "agendamentos_all" ON public.agendamentos FOR ALL TO authenticated USING (oficina_id = public.minha_oficina_id()) WITH CHECK (oficina_id = public.minha_oficina_id());
CREATE POLICY "fornecedores_all" ON public.fornecedores FOR ALL TO authenticated USING (oficina_id = public.minha_oficina_id()) WITH CHECK (oficina_id = public.minha_oficina_id());
CREATE POLICY "compras_all" ON public.compras FOR ALL TO authenticated USING (oficina_id = public.minha_oficina_id()) WITH CHECK (oficina_id = public.minha_oficina_id());
CREATE POLICY "compras_itens_all" ON public.compras_itens FOR ALL TO authenticated USING (EXISTS (SELECT 1 FROM public.compras c WHERE c.id = compra_id AND c.oficina_id = public.minha_oficina_id())) WITH CHECK (EXISTS (SELECT 1 FROM public.compras c WHERE c.id = compra_id AND c.oficina_id = public.minha_oficina_id()));
CREATE POLICY "caixa_saldos_all" ON public.caixa_saldos FOR ALL TO authenticated USING (oficina_id = public.minha_oficina_id()) WITH CHECK (oficina_id = public.minha_oficina_id());
CREATE POLICY "caixa_mov_all" ON public.caixa_movimentacoes FOR ALL TO authenticated USING (oficina_id = public.minha_oficina_id()) WITH CHECK (oficina_id = public.minha_oficina_id());

-- 14. BUCKET NO STORAGE PARA FOTOS DE MEDICAMENTOS, LOGOS E VISTORIAS DE PETS
INSERT INTO storage.buckets (id, name, public)
VALUES ('petpro-arquivos', 'petpro-arquivos', true)
ON CONFLICT (id) DO NOTHING;

CREATE POLICY "petpro_arquivos_read" ON storage.objects FOR SELECT TO public USING (bucket_id = 'petpro-arquivos');
CREATE POLICY "petpro_arquivos_upload" ON storage.objects FOR INSERT TO authenticated WITH CHECK (bucket_id = 'petpro-arquivos');
CREATE POLICY "petpro_arquivos_delete" ON storage.objects FOR DELETE TO authenticated USING (bucket_id = 'petpro-arquivos');
